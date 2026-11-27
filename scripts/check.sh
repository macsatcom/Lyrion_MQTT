#!/usr/bin/env bash
# Compile-check all plugin modules outside LMS, using throwaway Slim::* stubs.
# This only catches syntax/strict errors; behaviour must be tested in a real LMS.
set -euo pipefail
cd "$(dirname "$0")/.."

STUB=$(mktemp -d)
trap 'rm -rf "$STUB" "$STUB.inc"' EXIT
mk() { mkdir -p "$STUB/$(dirname "$1")"; printf '%s\n1;\n' "$2" > "$STUB/$1"; }

mk Slim/Utils/Log.pm 'package Slim::Utils::Log; use Exporter "import"; our @EXPORT=qw(logger); sub logger{bless{},"Slim::Utils::Log"} sub addLogCategory{bless{},"Slim::Utils::Log"} sub AUTOLOAD{1}'
mk Slim/Utils/Prefs.pm 'package Slim::Utils::Prefs; use Exporter "import"; our @EXPORT=qw(preferences); sub preferences{bless{},"Slim::Utils::Prefs"} sub AUTOLOAD{1}'
for m in Utils/Timers Utils/Network Control/Request Plugin/Base Web/Settings; do
  mk "Slim/$m.pm" "package Slim::${m//\//::}; sub new{bless{},shift}"
done
mk JSON/XS/VersionOneAndTwo.pm 'package JSON::XS::VersionOneAndTwo; use Exporter "import"; our @EXPORT=qw(to_json from_json); sub to_json{} sub from_json{}'
mk JSON/XS.pm 'package JSON::XS; sub new{bless{},shift} sub AUTOLOAD{$_[0]}'

# Plugin dir is mounted as Plugins/LyrionMQTT, like inside LMS.
mkdir -p "$STUB.inc/Plugins" && ln -s "$PWD/LyrionMQTT" "$STUB.inc/Plugins/LyrionMQTT"

for f in LyrionMQTT/MQTT/Simple.pm LyrionMQTT/*.pm; do
  f="Plugins/$f"
  perl -I"$STUB" -I"$STUB.inc" -e 'package main; use constant {DEBUGLOG=>1,INFOLOG=>1,WEBUI=>1};' \
       -e "require q{$f}; print qq{ok $f\n}" 
done
