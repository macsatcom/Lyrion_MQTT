# AGENTS.md

Lyrion Music Server (LMS 9.0+) plugin in Perl that publishes player state to MQTT, with Home Assistant discovery. It publishes only for now; command topics are planned.

## Layout
- `LyrionMQTT/` is the plugin. Its contents are zipped **flat**: `install.xml` must be at the zip root. Inside LMS this directory is `Plugins/LyrionMQTT/`.
- `Plugin.pm`: prefs, event subscriptions, 0.3 s coalescing timer, diffs state to emit events.
- `State.pm`: builds the snapshot by running the internal `status` query. Do not read `Slim::Schema::Track` directly; `status` already merges remote metadata (`getMetadataFor`) from radio, Spotty, TIDAL, AirPlay and similar sources.
- `MQTT.pm`: the only code that touches the socket. Keep its API (`configure/publish/connected/stop`) small so it can be swapped for a non-blocking client.
- `MQTT/Simple.pm`: vendored CPAN Net::MQTT::Simple 1.32, **renamed** to `Plugins::LyrionMQTT::MQTT::Simple` so no `@INC` or `lib/` handling is needed. Only change the package line and header when updating it.
- `Discovery.pm`: HA discovery. HA has no MQTT media_player, so it publishes sensors, binary_sensors and an image. Uses `default_entity_id`, not the removed `object_id`.

## Hard rules
- LMS is single-threaded. Never block: no LWP, no sleeps. Connects happen only in `MQTT.pm` (2 s timeout, 5 s→300 s backoff). Never call the vendored client's `tick()`/`publish()` without a live socket, because they reconnect implicitly.
- The vendored lib croaks on password login over plain TCP. `MQTT.pm` sets `MQTT_SIMPLE_ALLOW_INSECURE_LOGIN` locally around the login call.
- Retained topics (`status`, `<id>/state`, `<id>/availability`, discovery) must be republished in the `on_connect` callback (`_publishAll`).
- Topic ids are MACs with separators removed (`State->topicId`). Payloads carry both the MAC and the player name.
- Every key in `strings.txt` needs a TAB-indented `EN` line (tab before and after `EN`).

## Commands
- `scripts/check.sh`: compile-checks all modules against throwaway `Slim::*` stubs. It only catches syntax and strict errors; real behaviour needs a live LMS.
- `scripts/build.sh`: builds `dist/LyrionMQTT-<ver>.zip` and `dist/repo.xml` with the SHA1. The version is read from `install.xml`.
- To test against a broker locally, run `docker run --rm -p 1883:1883 eclipse-mosquitto:2` with a config that has `listener 1883` and `allow_anonymous true`.

## Release
- Bump `<version>` in `LyrionMQTT/install.xml`, commit, then tag `v<version>` and push the tag. `.github/workflows/release.yml` checks that the tag matches the version and uploads the zip and `repo.xml` as release assets, which gives download counts.
- Users subscribe to `https://github.com/macsatcom/Lyrion_MQTT/releases/latest/download/repo.xml`.
