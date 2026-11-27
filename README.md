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

## Topics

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

Discovery is off by default; tick **Home Assistant discovery** in the plugin settings to enable it. Each player then appears as a device with these entities:
Now playing (track details as attributes), Title, Artist, Album, Source, Mode,
Volume, Power, Playing, and Artwork (image).

## Notes

- There is no TLS yet. Username and password are sent in plain text.
- Use an IP address for the broker. A hostname is resolved synchronously and
  can briefly stall LMS.
- An unreachable broker costs at most about 2 s per reconnect attempt, with
  backoff from 5 s up to 5 min.

## License

GPLv2. Bundles [Net::MQTT::Simple](https://metacpan.org/pod/Net::MQTT::Simple)
1.32 by Juerd Waalboer (Perl licenses).
