#!/bin/zsh
#
# Package a foobar2000 macOS extension as .fb2k-component
#
# Usage: ./package.sh <extension_name>
# Example: ./package.sh simplaylist
#
# Creates foo_<name>.fb2k-component in the project root
#

set -e

SCRIPT_DIR="$(cd "$(dirname "${0}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

# Component name mapping (short name -> directory suffix and output name)
# All components use jl_ prefix for namespace clarity
typeset -A DIR_MAP=(
    ["effects_dsp"]="jl_effects_dsp"
    ["effects-dsp"]="jl_effects_dsp"
    ["simplaylist"]="jl_simplaylist"
    ["jl_simplaylist"]="jl_simplaylist"
    ["plorg"]="jl_plorg"
    ["jl_plorg"]="jl_plorg"
    ["waveform-seekbar"]="jl_wave_seekbar"
    ["waveform"]="jl_wave_seekbar"
    ["wave_seekbar"]="jl_wave_seekbar"
    ["jl_wave_seekbar"]="jl_wave_seekbar"
    ["scrobble"]="jl_scrobble"
    ["jl_scrobble"]="jl_scrobble"
    ["albumart"]="jl_album_art"
    ["album_art"]="jl_album_art"
    ["jl_album_art"]="jl_album_art"
    ["queue_manager"]="jl_queue_manager"
    ["queue-manager"]="jl_queue_manager"
    ["queuemanager"]="jl_queue_manager"
    ["queue"]="jl_queue_manager"
    ["jl_queue_manager"]="jl_queue_manager"
    ["biography"]="jl_biography"
    ["bio"]="jl_biography"
    ["jl_biography"]="jl_biography"
    ["tidal"]="jl_tidal"
    ["jl_tidal"]="jl_tidal"
    ["spectrum"]="jl_spectrum"
    ["spectrogram"]="jl_spectrogram"
    ["jl_spectrum"]="jl_spectrum"
    ["vectorscope"]="jl_vectorscope"
    ["jl_vectorscope"]="jl_vectorscope"
    ["jl_spectrogram"]="jl_spectrogram"
    ["levelmeter"]="jl_levelmeter"
    ["jl_levelmeter"]="jl_levelmeter"
    ["shell"]="jl_shell"
    ["jl_shell"]="jl_shell"
    ["playback-controls"]="jl_playback_controls"
    ["playback_controls"]="jl_playback_controls"
    ["bpm"]="jl_bpm"
    ["jl_bpm"]="jl_bpm"
    ["playlist-tabs"]="jl_playlist_tabs"
    ["playlist_tabs"]="jl_playlist_tabs"
    ["remote"]="jl_remote"
    ["jl_remote"]="jl_remote"
    ["intake"]="jl_intake"
)

if [ -z "$1" ]; then
    echo "Usage: $0 <extension_name>"
    echo ""
    echo "Available extensions:"
    echo "  simplaylist    - SimPlaylist"
    echo "  plorg          - Playlist Organizer"
    echo "  waveform-seekbar - Waveform Seekbar"
    echo "  scrobble       - Last.fm Scrobbler"
    echo "  albumart       - Album Art"
    echo "  queue_manager  - Queue Manager"
    echo "  biography      - Artist Biography"
    echo "  tidal          - Tidal Integration"
    echo "  spectrum       - Spectrum Analyzer"
    echo "  vectorscope    - Vectorscope"
    echo "  spectrogram    - Spectrogram"
    echo "  levelmeter     - Level Meter"
    echo "  shell          - JL Shell"
    echo "  playback-controls - Playback Controls"
    echo "  bpm            - BPM Analyzer"
    echo "  playlist-tabs  - Playlist Tabs"
    echo "  remote         - LAN Remote"
    echo "  intake         - Intake"
    exit 1
fi

INPUT_NAME="$1"
DIR_NAME="${DIR_MAP[$INPUT_NAME]}"

if [ -z "$DIR_NAME" ]; then
    echo "Error: Unknown extension '$INPUT_NAME'"
    echo "Valid names: simplaylist, plorg, waveform-seekbar, scrobble, albumart, queue_manager, biography, tidal, spectrum, vectorscope, spectrogram, levelmeter, bpm, playlist-tabs, shell, playback-controls, remote, intake"
    exit 1
fi

EXT_DIR="$PROJECT_ROOT/extensions/foo_${DIR_NAME}_mac"
# Playback Controls' folder ends in _ext, not _mac
if [ "$DIR_NAME" = "jl_playback_controls" ]; then
    EXT_DIR="$PROJECT_ROOT/extensions/foo_jl_playback_controls_ext"
fi
BUILD_DIR="$EXT_DIR/build/Release"
COMPONENT_NAME="foo_${DIR_NAME}.component"
OUTPUT_FILE="foo_${DIR_NAME}.fb2k-component"

# Check extension exists
if [ ! -d "$EXT_DIR" ]; then
    echo "Error: Extension directory not found: $EXT_DIR"
    exit 1
fi

# Check build exists
if [ ! -d "$BUILD_DIR/$COMPONENT_NAME" ]; then
    echo "Error: Built component not found: $BUILD_DIR/$COMPONENT_NAME"
    echo "Run ./Scripts/build.sh in $EXT_DIR first"
    exit 1
fi

# Create temp directory for packaging
TEMP_DIR=$(mktemp -d)
trap "rm -rf $TEMP_DIR" EXIT

# Create mac subdirectory structure (required format)
mkdir -p "$TEMP_DIR/mac"
cp -R "$BUILD_DIR/$COMPONENT_NAME" "$TEMP_DIR/mac/"

# Create the fb2k-component archive
cd "$TEMP_DIR"
zip -r "$PROJECT_ROOT/$OUTPUT_FILE" mac/

echo ""
echo "Created: $OUTPUT_FILE"
echo "Size: $(du -h "$PROJECT_ROOT/$OUTPUT_FILE" | cut -f1)"
echo ""
echo "Ready for distribution via GitHub Releases or foobar2000.org"
