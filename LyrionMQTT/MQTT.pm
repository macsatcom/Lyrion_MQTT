package Plugins::LyrionMQTT::MQTT;

# Thin, guarded wrapper around the vendored blocking MQTT client.
#
# LMS is single-threaded: anything that blocks here stalls audio on every
# player. Rules enforced in this module:
#   * connects only happen from connect_if_due(), never implicitly on publish
#   * connect uses a short socket Timeout and exponential backoff on failure
#   * publish() silently drops messages while disconnected; retained topics
#     are remembered and replayed by the caller via the on_connect callback
# Keep the public interface (configure/publish/connected/stop) small
# so it can later be replaced by a non-blocking client (needed for commands).

use strict;

use Time::HiRes;

use Slim::Utils::Log;
use Slim::Utils::Timers;

use Plugins::LyrionMQTT::MQTT::Simple;

my $log = logger('plugin.lyrionmqtt');

use constant CONNECT_TIMEOUT => 2;
use constant BACKOFF_MIN     => 5;
use constant BACKOFF_MAX     => 300;
use constant TICK_INTERVAL   => 5;

my $client;        # Plugins::LyrionMQTT::MQTT::Client instance
my %cfg;
my $backoff = BACKOFF_MIN;
my $nextAttempt = 0;
my $onConnect;     # callback after a successful (re)connect
my $wasConnected = 0;

# $args: host, port, username, password, client_id, will_topic, on_connect
sub configure {
	my ($class, %args) = @_;

	$class->stop(1);

	%cfg = %args;
	$onConnect = $args{on_connect};
	$backoff = BACKOFF_MIN;
	$nextAttempt = 0;

	return unless $cfg{host};

	Slim::Utils::Timers::killTimers(undef, \&_tick);
	_tick();
}

sub connected {
	return $client && $client->{socket} ? 1 : 0;
}

sub publish {
	my ($class, $topic, $payload, $retain) = @_;

	return 0 unless connected();

	my $ok = eval {
		$retain ? $client->retain($topic, $payload) : $client->publish($topic, $payload);
		1;
	};

	if (!$ok) {
		$log->warn("Publish to $topic failed: $@");
		_dropped();
		return 0;
	}

	if (!connected()) {
		_dropped();
		return 0;
	}

	main::DEBUGLOG && $log->is_debug && $log->debug("-> $topic " . (defined $payload ? $payload : ''));
	return 1;
}

# Graceful shutdown: publish offline status, then disconnect.
sub stop {
	my ($class, $quiet) = @_;

	Slim::Utils::Timers::killTimers(undef, \&_tick);

	if (connected()) {
		eval {
			$client->retain($cfg{will_topic}, 'offline') if $cfg{will_topic};
			$client->disconnect;
		};
	}

	$client = undef;
	$wasConnected = 0;
}

sub _tick {
	Slim::Utils::Timers::killTimers(undef, \&_tick);

	if (connected()) {
		# Reads pending input (PINGRESP / CONNACK / EOF) and sends keepalive.
		# Must only be called with a live socket: tick() reconnects implicitly.
		eval { $client->tick(0) };
		_dropped() if $@ || !connected();
	}

	if (!connected() && $cfg{host} && Time::HiRes::time() >= $nextAttempt) {
		_connect();
	}

	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + TICK_INTERVAL, \&_tick);
}

sub _connect {
	my $server = $cfg{host} . ':' . ($cfg{port} || 1883);
	$server = "[$cfg{host}]:" . ($cfg{port} || 1883) if $cfg{host} =~ /:/ && $cfg{host} !~ /^\[/;

	main::INFOLOG && $log->is_info && $log->info("Connecting to MQTT broker $server");

	$client = Plugins::LyrionMQTT::MQTT::Client->new($server, { Timeout => CONNECT_TIMEOUT });
	$client->{lyrion_client_id} = $cfg{client_id};
	$client->last_will($cfg{will_topic}, 'offline', 1) if $cfg{will_topic};

	if (defined $cfg{username} && length $cfg{username}) {
		# Net::MQTT::Simple refuses passwords over plain TCP unless this is set.
		local $ENV{MQTT_SIMPLE_ALLOW_INSECURE_LOGIN} = 1;
		$client->login($cfg{username}, (defined $cfg{password} && length $cfg{password}) ? $cfg{password} : undef);
	}

	# Suppress the library's own warn() on connect failure; we log instead.
	my $ok = eval {
		local $SIG{__WARN__} = sub { main::INFOLOG && $log->is_info && $log->info(@_) };
		$client->_connect;
		1;
	};

	if (!$ok || !connected()) {
		$log->warn("MQTT connect to $server failed" . ($@ ? ": $@" : '') . "; retrying in ${backoff}s");
		$client = undef;
		$nextAttempt = Time::HiRes::time() + $backoff;
		$backoff = $backoff * 2 > BACKOFF_MAX ? BACKOFF_MAX : $backoff * 2;
		return;
	}

	$log->warn("Connected to MQTT broker $server");
	$backoff = BACKOFF_MIN;
	$wasConnected = 1;

	publish(__PACKAGE__, $cfg{will_topic}, 'online', 1) if $cfg{will_topic};

	if ($onConnect) {
		eval { $onConnect->() };
		$log->error("on_connect callback failed: $@") if $@;
	}
}

sub _dropped {
	$log->warn('MQTT connection lost') if $wasConnected;
	$wasConnected = 0;
	$client = undef;
	$nextAttempt = Time::HiRes::time() + $backoff;
}

package Plugins::LyrionMQTT::MQTT::Client;

use strict;
use base qw(Plugins::LyrionMQTT::MQTT::Simple);

# Stable client id instead of the library's random one.
sub _client_identifier {
	my $self = shift;
	return $self->{lyrion_client_id} || $self->SUPER::_client_identifier();
}

1;
