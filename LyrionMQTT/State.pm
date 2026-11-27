package Plugins::LyrionMQTT::State;

# Builds the per-player JSON state snapshot.
#
# Uses the internal `status` query rather than reading Slim::Schema::Track
# directly: `status` already merges remote metadata from protocol handlers
# (getMetadataFor), which is what makes radio, podcasts, Spotify/Spotty,
# TIDAL/Qobuz and AirPlay (ShairTunes2W) inputs report proper titles/artwork.

use strict;

use Slim::Control::Request;
use Slim::Utils::Log;
use Slim::Utils::Network;
use Slim::Utils::Prefs;

my $log   = logger('plugin.lyrionmqtt');
my $prefs = preferences('plugin.lyrionmqtt');
my $serverPrefs = preferences('server');

# status tags: a artist, A role artists (albumartist...), l album, g genre,
# y year, t tracknum, d duration, c coverid, K artwork_url, N remote_title,
# o content type, u url (only used to derive the scheme, never published), x remote
use constant STATUS_TAGS => 'tags:aAlgytdcKNoux';

# Topic-safe player id: MAC without separators, lower case.
sub topicId {
	my ($class, $client) = @_;
	my $id = lc($client->id);
	$id =~ s/[^a-z0-9]//g;
	return $id;
}

sub build {
	my ($class, $client) = @_;

	my $request = Slim::Control::Request::executeRequest($client, ['status', '-', 1, STATUS_TAGS]);
	my $r = $request ? $request->getResults : {};

	my $volume = $r->{'mixer volume'} // 0;

	my $state = {
		player_id   => $client->id,
		player_name => $client->name,
		model       => $client->modelName || $client->model,
		connected   => $client->connected ? \1 : \0,
		power       => $r->{power} ? \1 : \0,
		mode        => $r->{mode} || 'stop',
		volume      => abs($volume) + 0,
		muted       => $volume < 0 ? \1 : \0,
		shuffle     => ($r->{'playlist shuffle'} || 0) + 0,
		repeat      => ($r->{'playlist repeat'} || 0) + 0,
		sync_group  => _syncGroup($client),
		playlist    => {
			index => defined $r->{playlist_cur_index} ? $r->{playlist_cur_index} + 0 : undef,
			size  => ($r->{playlist_tracks} || 0) + 0,
		},
		track       => undef,
		source      => undef,
		ts          => time(),
	};

	my $song = ($r->{playlist_loop} && $r->{playlist_loop}->[0]) || undef;

	if ($song) {
		my $remote = $r->{remote} || $song->{remote} ? 1 : 0;
		my $meta   = ($remote && ref $r->{remoteMeta} eq 'HASH') ? $r->{remoteMeta} : {};

		my $pick = sub { for (@_) { return $_ if defined $_ && length $_ } undef };

		my $duration = $pick->($meta->{duration}, $song->{duration}, $r->{duration});

		$state->{track} = {
			title       => $pick->($meta->{title}, $song->{title}),
			artist      => $pick->($meta->{artist}, $song->{artist}),
			albumartist => $pick->($song->{albumartist}, $song->{artist}),
			album       => $pick->($meta->{album}, $song->{album}),
			year        => _num($pick->($meta->{year}, $song->{year})),
			genre       => $pick->($meta->{genre}, $song->{genre}),
			tracknum    => _num($song->{tracknum}),
			duration    => _num($duration),
			position    => _num($r->{time}),
			artwork_url => _artwork($pick->($meta->{artwork_url}, $song->{artwork_url}), $song->{coverid}),
		};

		my ($scheme) = ($song->{url} // '') =~ /^([a-z][a-z0-9+.\-]*):/i;
		$scheme = lc($scheme // '');

		$state->{source} = {
			type         => _sourceType($scheme, $remote, $duration),
			remote       => $remote ? \1 : \0,
			url_scheme   => $scheme || undef,
			station      => $remote ? $pick->($song->{remote_title}, $r->{current_title}) : undef,
			content_type => $song->{type},
		};
	}

	return $state;
}

# Fields excluded when deciding whether state changed (they tick constantly).
sub fingerprint {
	my ($class, $state) = @_;
	my %s = %$state;
	delete $s{ts};
	if ($s{track}) {
		my %t = %{$s{track}};
		delete $t{position};
		$s{track} = \%t;
	}
	return \%s;
}

sub _syncGroup {
	my $client = shift;
	return [] unless $client->isSynced;
	return [ map { $_->id } $client->syncGroupActiveMembers ];
}

sub _num {
	my $v = shift;
	return undef unless defined $v && $v =~ /^-?\d+(?:\.\d+)?$/;
	return $v + 0;
}

my %SCHEMES = (
	file    => 'local',
	spotify => 'spotify',
	tidal   => 'tidal',
	wimp    => 'tidal',
	qobuz   => 'qobuz',
	deezer  => 'deezer',
	airplay => 'airplay',
	upnp    => 'upnp',
	db      => 'local',
);

sub _sourceType {
	my ($scheme, $remote, $duration) = @_;
	return $SCHEMES{$scheme} if $scheme && $SCHEMES{$scheme};
	return 'local' unless $remote;
	# Plain http(s) streams: no known duration => live radio, else on-demand
	# (podcast episodes, other services). Consumers can refine via url_scheme.
	return ($duration && $duration > 0) ? 'stream' : 'radio';
}

sub baseUrl {
	my $base = $prefs->get('base_url');
	if (!$base) {
		$base = 'http://' . Slim::Utils::Network::serverAddr() . ':' . ($serverPrefs->get('httpport') || 9000);
	}
	$base =~ s/^\s+|\s+$//g;
	# Users often enter "host:port"; HA rejects URLs without a scheme.
	$base = "http://$base" unless $base =~ m{^https?://}i;
	$base =~ s{/+$}{};
	return $base;
}

sub _artwork {
	my ($url, $coverid) = @_;

	if ((!$url || $url =~ m{^/?music/}) && $coverid) {
		$url = "/music/$coverid/cover.jpg";
	}

	return undef unless $url;
	return $url if $url =~ m{^https?://}i;

	$url = "/$url" unless $url =~ m{^/};
	return baseUrl() . $url;
}

1;
