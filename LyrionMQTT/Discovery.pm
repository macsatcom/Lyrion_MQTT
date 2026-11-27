package Plugins::LyrionMQTT::Discovery;

# Home Assistant MQTT discovery. HA has no MQTT media_player platform, so each
# LMS player becomes an HA device with sensors / binary_sensors / an image.
# All entities read the single retained PREFIX/<id>/state JSON topic.
# Future command support: add switch/number/button entities to the same device.

use strict;

use JSON::XS::VersionOneAndTwo;

use Slim::Utils::Prefs;

use Plugins::LyrionMQTT::MQTT;
use Plugins::LyrionMQTT::State;

my $prefs = preferences('plugin.lyrionmqtt');

# [component, key, name, extra config]
my @ENTITIES = (
	[ 'sensor', 'now_playing', 'Now playing', {
		value_template => "{% set t = value_json.track %}{{ ((t.artist ~ ' - ' ~ t.title) if t and t.artist else (t.title if t and t.title else 'Idle'))[:255] }}",
		json_attributes_topic    => '%STATE%',
		json_attributes_template => '{{ (value_json.track or {}) | tojson }}',
		icon => 'mdi:music',
	} ],
	[ 'sensor', 'title',  'Title',  { value_template => "{{ (value_json.track.title if value_json.track else '')[:255] }}", icon => 'mdi:music-note' } ],
	[ 'sensor', 'artist', 'Artist', { value_template => "{{ (value_json.track.artist if value_json.track else '')[:255] }}", icon => 'mdi:account-music' } ],
	[ 'sensor', 'album',  'Album',  { value_template => "{{ (value_json.track.album if value_json.track else '')[:255] }}", icon => 'mdi:album' } ],
	[ 'sensor', 'source', 'Source', { value_template => "{{ value_json.source.type if value_json.source else 'none' }}", icon => 'mdi:import' } ],
	[ 'sensor', 'mode',   'Mode',   {
		value_template => '{{ value_json.mode }}',
		device_class   => 'enum',
		options        => [ 'play', 'pause', 'stop' ],
		icon           => 'mdi:play-pause',
	} ],
	[ 'sensor', 'volume', 'Volume', {
		value_template      => '{{ value_json.volume }}',
		unit_of_measurement => '%',
		state_class         => 'measurement',
		icon                => 'mdi:volume-high',
	} ],
	[ 'binary_sensor', 'power', 'Power', {
		value_template => "{{ 'ON' if value_json.power else 'OFF' }}",
		device_class   => 'power',
	} ],
	[ 'binary_sensor', 'playing', 'Playing', {
		value_template => "{{ 'ON' if value_json.mode == 'play' else 'OFF' }}",
		device_class   => 'running',
		icon           => 'mdi:play',
	} ],
	[ 'image', 'artwork', 'Artwork', {
		url_topic    => '%STATE%',
		url_template => "{{ value_json.track.artwork_url if value_json.track and value_json.track.artwork_url else '' }}",
	} ],
);

sub enabled { $prefs->get('discovery') ? 1 : 0 }

sub _topic {
	my ($component, $id, $key) = @_;
	my $dprefix = $prefs->get('discovery_prefix') || 'homeassistant';
	return "$dprefix/$component/lyrionmqtt_$id/$key/config";
}

sub publish {
	my ($class, $client) = @_;
	return unless enabled();

	my $id     = Plugins::LyrionMQTT::State->topicId($client);
	my $prefix = $prefs->get('topic_prefix');
	my $state  = "$prefix/$id/state";

	my $device = {
		identifiers  => [ "lyrionmqtt_$id" ],
		connections  => [ [ 'mac', lc($client->id) ] ],
		name         => $client->name,
		model        => $client->modelName || $client->model,
		manufacturer => 'Lyrion Music Server',
		configuration_url => Plugins::LyrionMQTT::State::baseUrl(),
	};

	for my $e (@ENTITIES) {
		my ($component, $key, $name, $extra) = @$e;

		my $config = {
			name      => $name,
			unique_id => "lyrionmqtt_${id}_$key",
			# HA >= 2025.10 uses default_entity_id (object_id is deprecated/removed)
			default_entity_id => "$component.lyrion_" . _slug($client->name) . "_$key",
			device    => $device,
			availability_mode => 'all',
			availability => [
				{ topic => "$prefix/status" },
				{ topic => "$prefix/$id/availability" },
			],
			origin => { name => 'LyrionMQTT', support_url => 'https://github.com/macsatcom/Lyrion_MQTT' },
		};
		$config->{state_topic} = $state unless $component eq 'image';

		for my $k (keys %$extra) {
			my $v = $extra->{$k};
			$v = $state if !ref $v && $v eq '%STATE%';
			$config->{$k} = $v;
		}

		Plugins::LyrionMQTT::MQTT->publish(_topic($component, $id, $key), to_json($config), 1);
	}
}

# Remove the device from HA (player forgotten / discovery disabled).
sub remove {
	my ($class, $id) = @_;
	for my $e (@ENTITIES) {
		Plugins::LyrionMQTT::MQTT->publish(_topic($e->[0], $id, $e->[1]), '', 1);
	}
}

sub _slug {
	my $s = lc(shift // '');
	$s =~ s/[^a-z0-9]+/_/g;
	$s =~ s/^_+|_+$//g;
	return $s || 'player';
}

1;
