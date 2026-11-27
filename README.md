# Lyrion MQTT

A Lyrion Music Server (LMS 9.0+) plugin that publishes player state and
now-playing information to an MQTT broker. Home Assistant discovery is optional.

## Install

In LMS go to *Settings → Manage Plugins*. At the bottom, add this repository URL:

```
https://github.com/macsatcom/Lyrion_MQTT/releases/latest/download/repo.xml
```

Then enable **Lyrion MQTT** and restart LMS. Configure the broker under
*Settings → Advanced → Lyrion MQTT*.

## What it tells you

For every player connected to your Lyrion server, the plugin reports what is
going on, as it happens. In plain terms:

- **Which player:** its name (for example "Kitchen"), its hardware model, and
  whether it is switched on and connected to the server.
- **What it is doing:** playing, paused or stopped, the volume, and whether it
  is muted, shuffling or repeating. If players are grouped to play the same
  music, it says which ones.
- **What is playing:** the song title, artist, album, year, genre, track number,
  how long the song is, and a link to the album cover.
- **Where the music comes from:** your own music library, an internet radio
  station (with the station name), or a streaming service such as Spotify,
  TIDAL or Qobuz, or AirPlay.
- **Where it is in the queue:** for example "song 4 of 12".

Every time something changes, such as a new song starting, the music being
paused, the volume being turned up or the player being switched off, a fresh
update is sent. A separate, short message also announces *what* happened
("new song", "paused", "stopped", "switched on/off", "volume changed"), which
is handy for triggering automations like "dim the lights when the music
starts".

The plugin also tells you whether the Lyrion server itself is online, and
whether each player is reachable.

What it does **not** do (yet): it cannot control the players. It only reports.
It also does not send a running clock while a song plays; it sends the
position only at the moment of each update.

## Topics

This section is the technical reference for the messages described above.

`<id>` is the player MAC address in lower case with no separators, for example `00aabbccddee`.
The prefix defaults to `lyrion`.

| Topic | Retained | Payload |
|---|---|---|
| `lyrion/status` | yes | `online` / `offline` (MQTT last will) |
| `lyrion/<id>/availability` | yes | `online` / `offline` (player connected to LMS) |
| `lyrion/<id>/state` | yes | full JSON snapshot (below) |
| `lyrion/<id>/event` | no | `{"event": "newsong"\|"play"\|"pause"\|"stop"\|"power"\|"volume", ...}` |

Example `state`:

```json
{
  "player_id": "00:aa:bb:cc:dd:ee", "player_name": "Kitchen", "model": "SqueezeLite",
  "connected": true, "power": true, "mode": "play", "volume": 42, "muted": false,
  "shuffle": 0, "repeat": 0, "sync_group": [],
  "playlist": {"index": 3, "size": 12},
  "track": {"title": "...", "artist": "...", "albumartist": "...", "album": "...",
            "year": 1999, "genre": "...", "tracknum": 4, "duration": 241.3,
            "position": 12.0, "artwork_url": "http://lms:9000/music/abc123/cover.jpg"},
  "source": {"type": "local", "remote": false, "url_scheme": "file",
             "station": null, "content_type": "flc"},
  "ts": 1764230000
}
```

`source.type` is one of `local`, `radio`, `stream`, `spotify`, `tidal`, `qobuz`,
`deezer`, `airplay`, `upnp`, or the raw URL scheme. `position` is the value at
publish time; it is not updated continuously.

## Home Assistant

Discovery is off by default; tick **Home Assistant discovery** in the plugin settings to enable it. Each player then appears in Home Assistant as its own device (under the MQTT integration) showing:

- **Now playing:** "Artist - Title", with all track details available as attributes
- **Title**, **Artist** and **Album**
- **Source:** local library, radio, Spotify and so on
- **Mode:** play, pause or stop
- **Volume** in percent
- **Power:** on or off
- **Playing:** on while music is playing
- **Artwork:** the album cover as an image

These devices are separate from Home Assistant's own Squeezebox/Lyrion
integration, so you can use both side by side.

## Notes

- There is no TLS yet. Username and password are sent in plain text.
- Use an IP address for the broker. A hostname is resolved synchronously and
  can briefly stall LMS.
- An unreachable broker costs at most about 2 s per reconnect attempt, with
  backoff from 5 s up to 5 min.

## License

GPLv2. Bundles [Net::MQTT::Simple](https://metacpan.org/pod/Net::MQTT::Simple)
1.32 by Juerd Waalboer (Perl licenses).
