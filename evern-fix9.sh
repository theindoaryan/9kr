#!/bin/sh
# Ninth one-shot fix. fix8's library lookup came back empty for most libraries.
# This one takes the library dirs from the nix-shell's own linker flags
# (NIX_LDFLAGS), with pkg-config as a second source. It:
#   1. undoes fix8's patch of scripts/nixos-setup.sh and applies the new one
#   2. fixes the binaries already installed in ~/.local
#   3. deletes itself (and evern-fix8.sh) when everything worked
#
# Copy it into the EvernWM directory and run:  sh evern-fix9.sh
set -eu

F=scripts/nixos-setup.sh
[ -f "$F" ] || { echo "run this from the EvernWM directory (scripts/nixos-setup.sh not found)" >&2; exit 1; }
command -v nix-shell >/dev/null 2>&1 || { echo "nix-shell not found" >&2; exit 1; }

SELF=$0
PREFIX=${PREFIX:-$HOME/.local}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/snippet" <<'SNIP'
    # evern-fix9: bake the Nix store library dirs into what we installed
    say "fixing rpaths"
    D=
    for t in ${NIX_LDFLAGS:-}; do
        case $t in
            -L/nix/store/*)
                d=${t#-L}
                [ -d "$d" ] || continue
                case ":$D:" in *":$d:"*) ;; *) D=${D:+$D:}$d ;; esac ;;
        esac
    done
    for p in wayland-server libdrm libdrm_intel libdrm_nouveau libinput xkbcommon pixman-1 libudev fontconfig freetype2; do
        d=$(pkg-config --variable=libdir "$p" 2>/dev/null) || continue
        [ -d "$d" ] || continue
        case ":$D:" in *":$d:"*) ;; *) D=${D:+$D:}$d ;; esac
    done
    RP="$PREFIX/lib:$D"
    for f in $(find "$PREFIX" -type f \( -name evern -o -name evernpick -o -name 'libswc.so*' -o -name 'libneuwld.so*' \)); do
        patchelf --force-rpath --set-rpath "$RP" "$f"
        echo "patched $f"
        if ldd "$f" 2>&1 | grep 'not found'; then
            echo "still missing libraries in $f" >&2
            echo "rpath was: $RP" >&2
            exit 1
        fi
    done

SNIP

# 1. get nixos-setup.sh back to a clean state, then patch it once
if grep -q 'evern-fix8' "$F"; then
    if [ -f "$F.bak-fix8" ]; then
        cp "$F.bak-fix8" "$F"
        echo "undid the fix8 patch"
    else
        echo "fix8 patch found but no backup; fix the script by hand" >&2; exit 1
    fi
fi
if grep -q 'evern-fix9' "$F"; then
    echo "nixos-setup.sh already patched"
else
    grep -q '# swc-launch will run as root' "$F" || { echo "unexpected nixos-setup.sh layout; nothing changed" >&2; exit 1; }
    cp "$F" "$F.bak-fix9"
    awk -v snip="$TMP/snippet" '
        /# swc-launch will run as root/ && !done {
            while ((getline line < snip) > 0) print line
            done = 1
        }
        { print }
    ' "$F.bak-fix9" > "$F"
    sh -n "$F" || { echo "patched script has a syntax error, restoring" >&2; cp "$F.bak-fix9" "$F"; exit 1; }
    echo "patched $F (backup: $F.bak-fix9)"
fi

# 2. fix what is already installed
cat > "$TMP/live.sh" <<LIVE
set -eu
PREFIX='$PREFIX'
say() { printf '==> %s\n' "\$*"; }
LIVE
cat "$TMP/snippet" >> "$TMP/live.sh"

nix-shell -p patchelf pkg-config wayland libdrm libinput libxkbcommon pixman udev fontconfig freetype --run "sh '$TMP/live.sh'"

# 3. done: remove the fix scripts
echo "all good. Now run from a TTY:  swc-launch evern"
rm -f -- evern-fix8.sh "$SELF"
