package Plugins::LyrionMQTT::Settings;

use strict;
use base qw(Slim::Web::Settings);

use Slim::Utils::Prefs;

my $prefs = preferences('plugin.lyrionmqtt');

sub name { 'PLUGIN_LYRIONMQTT' }

sub page { 'plugins/LyrionMQTT/settings/basic.html' }

sub prefs {
	return ($prefs, qw(host port username password client_id topic_prefix base_url discovery discovery_prefix));
}

sub handler {
	my ($class, $client, $params) = @_;

	if ($params->{saveSettings}) {
		# Unchecked checkboxes are not submitted.
		$params->{pref_discovery} = $params->{pref_discovery} ? 1 : 0;
	}

	# Status reflects the state before any reconnect triggered by this save;
	# reload the page to see the result.
	$params->{mqtt_connected} = Plugins::LyrionMQTT::MQTT->connected;

	return $class->SUPER::handler($client, $params);
}

1;
