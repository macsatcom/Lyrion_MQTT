package Plugins::LyrionMQTT::Plugin;

use strict;
use base qw(Slim::Plugin::Base);

use JSON::XS::VersionOneAndTwo;
use JSON::XS;
use Time::HiRes;

use Slim::Control::Request;
use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Timers;

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.lyrionmqtt',
	defaultLevel => 'WARN',
	description  => 'PLUGIN_LYRIONMQTT',
});

my $prefs = preferences('plugin.lyrionmqtt');

# Loaded after the log category exists (they call logger() at load time).
require Plugins::LyrionMQTT::MQTT;
require Plugins::LyrionMQTT::State;
require Plugins::LyrionMQTT::Discovery;

# Coalesce bursts (stop -> newsong -> play, volume drags) into one publish.
use constant FLUSH_DELAY => 0.3;

my %last;   # topicId => { fp => canonical json, track_key, mode, power, volume }
my $json = JSON::XS->new->canonical(1)->utf8(1);

sub initPlugin {
	my $class = shift;

	$prefs->init({
		host             => '',
		port             => 1883,
		username         => '',
		password         => '',
		client_id        => '',
		topic_prefix     => 'lyrion',
		base_url         => '',
		discovery        => 0,
		discovery_prefix => 'homeassistant',
	});

	$prefs->setValidate({ 'validator' => 'intlimit', 'low' => 1, 'high' => 65535 }, 'port');
	$prefs->setChange(\&_reconfigure, qw(host port username password client_id topic_prefix));
	$prefs->setChange(\&_discoveryChanged, qw(discovery discovery_prefix));

	if (main::WEBUI) {
		require Plugins::LyrionMQTT::Settings;
		Plugins::LyrionMQTT::Settings->new;
	}

	Slim::Control::Request::subscribe(\&_onEvent, [[
		'playlist', 'play', 'pause', 'stop', 'power', 'mixer',
		'client', 'sync', 'newmetadata', 'name',
	]]);

	_reconfigure();

	$class->SUPER::initPlugin(@_);
}

sub shutdownPlugin {
	Slim::Control::Request::unsubscribe(\&_onEvent);
	Plugins::LyrionMQTT::MQTT->stop;
}

sub _prefix { $prefs->get('topic_prefix') || 'lyrion' }

sub _reconfigure {
	%last = ();

	my $clientId = $prefs->get('client_id');
	if (!$clientId) {
		my $uuid = preferences('server')->get('server_uuid') || '';
		$uuid =~ s/[^a-zA-Z0-9]//g;
		$clientId = 'lyrionmqtt-' . (substr($uuid, 0, 8) || int(rand(1e8)));
	}

	Plugins::LyrionMQTT::MQTT->configure(
		host       => $prefs->get('host'),
		port       => $prefs->get('port'),
		username   => $prefs->get('username'),
		password   => $prefs->get('password'),
		client_id  => $clientId,
		will_topic => _prefix() . '/status',
		on_connect => \&_publishAll,
	);
}

sub _discoveryChanged {
	my ($pref, $value) = @_;
	return unless Plugins::LyrionMQTT::MQTT->connected;

	for my $client (Slim::Player::Client::clients()) {
		if (Plugins::LyrionMQTT::Discovery::enabled()) {
			Plugins::LyrionMQTT::Discovery->publish($client);
		}
		elsif ($pref eq 'discovery') {
			Plugins::LyrionMQTT::Discovery->remove(Plugins::LyrionMQTT::State->topicId($client));
		}
	}
}

# Called after every (re)connect: retained topics must be republished.
sub _publishAll {
	%last = ();
	for my $client (Slim::Player::Client::clients()) {
		_announce($client);
		_flush($client);
	}
}

sub _announce {
	my $client = shift;
	my $id = Plugins::LyrionMQTT::State->topicId($client);
	Plugins::LyrionMQTT::Discovery->publish($client);
	Plugins::LyrionMQTT::MQTT->publish(_prefix() . "/$id/availability", $client->connected ? 'online' : 'offline', 1);
}

sub _onEvent {
	my $request = shift;
	my $client  = $request->client or return;

	return unless Plugins::LyrionMQTT::MQTT->connected;

	my $cmd = $request->getRequest(0) // '';
	my $sub = $request->getRequest(1) // '';

	if ($cmd eq 'client') {
		my $id = Plugins::LyrionMQTT::State->topicId($client);

		if ($sub eq 'forget') {
			Slim::Utils::Timers::killTimers($client, \&_flush);
			delete $last{$id};
			Plugins::LyrionMQTT::MQTT->publish(_prefix() . "/$id/availability", 'offline', 1);
			Plugins::LyrionMQTT::MQTT->publish(_prefix() . "/$id/state", '', 1);
			Plugins::LyrionMQTT::Discovery->remove($id) if Plugins::LyrionMQTT::Discovery::enabled();
			return;
		}
		elsif ($sub eq 'disconnect') {
			Plugins::LyrionMQTT::MQTT->publish(_prefix() . "/$id/availability", 'offline', 1);
		}
		elsif ($sub eq 'new' || $sub eq 'reconnect') {
			_announce($client);
		}
	}
	elsif ($cmd eq 'name') {
		# Player renamed: refresh device name in HA.
		Plugins::LyrionMQTT::Discovery->publish($client);
	}
	elsif ($cmd eq 'mixer' && $sub ne 'volume' && $sub ne 'muting') {
		return;   # bass/treble etc. are not published
	}

	Slim::Utils::Timers::killTimers($client, \&_flush);
	Slim::Utils::Timers::setTimer($client, Time::HiRes::time() + FLUSH_DELAY, \&_flush);
}

sub _flush {
	my $client = shift;
	return unless $client && Plugins::LyrionMQTT::MQTT->connected;

	my $state = eval { Plugins::LyrionMQTT::State->build($client) };
	if (!$state) {
		$log->error('Failed to build state for ' . $client->name . ": $@");
		return;
	}

	my $id   = Plugins::LyrionMQTT::State->topicId($client);
	my $fp   = $json->encode(Plugins::LyrionMQTT::State->fingerprint($state));
	my $prev = $last{$id};

	return if $prev && $prev->{fp} eq $fp;

	my $t = $state->{track};
	my $trackKey = $t
		? join("\x1f", map { $_ // '' } $t->{title}, $t->{artist}, $t->{album}, $state->{playlist}{index})
		: '';
	my $power = $state->{power} ? 1 : 0;

	my @events;
	if (!$prev) {
		# first snapshot after (re)connect: state only, no events
	}
	else {
		push @events, 'newsong' if $trackKey ne $prev->{track_key} && $t && defined $t->{title};
		push @events, $state->{mode} if $state->{mode} ne $prev->{mode};
		push @events, 'power'   if $power != $prev->{power};
		push @events, 'volume'  if $state->{volume} != $prev->{volume} || ${$state->{muted}} != $prev->{muted};
	}

	$last{$id} = {
		fp        => $fp,
		track_key => $trackKey,
		mode      => $state->{mode},
		power     => $power,
		volume    => $state->{volume},
		muted     => ${$state->{muted}} ? 1 : 0,
	};

	my $base = _prefix() . "/$id";
	Plugins::LyrionMQTT::MQTT->publish("$base/state", $json->encode($state), 1);

	for my $event (@events) {
		Plugins::LyrionMQTT::MQTT->publish("$base/event", $json->encode({
			event       => $event,
			player_id   => $state->{player_id},
			player_name => $state->{player_name},
			mode        => $state->{mode},
			power       => $state->{power},
			volume      => $state->{volume},
			track       => $state->{track},
			source      => $state->{source},
			ts          => $state->{ts},
		}), 0);
	}
}

1;
