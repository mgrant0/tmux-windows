#!/bin/sh
# shellcheck disable=SC2016 # make variables are meant to stay unexpanded
#
# Build tmux.exe for native Windows on Linux or macOS with llvm-mingw.
#
#	win32/build.sh x86_64|aarch64 [directory]
#
# Run from the top of the source tree. Needs on PATH: the llvm-mingw tools
# for the architecture (x86_64-w64-mingw32-clang and so on, from
# https://github.com/mstorsjo/llvm-mingw, a UCRT build), curl, a tar that
# reads .zst, pkg-config, autoconf, automake, make and yacc or bison.
#
# It fetches libevent's release tarball and the MSYS2 packages of libsystre,
# libtre, gettext-runtime, libiconv and libutf8proc, each checked against the
# SHA-256 below, builds tmux.exe linked with them statically, and leaves in
# the directory (build-<arch> unless given):
#
#	tmux.exe		stripped, ready to copy anywhere
#	tmux-debug.exe		the same with its symbols
#	*-test.exe		the tests of the Windows layer (win32/regress)
#	licences/		the licence of tmux and of each library in it
#	VERSIONS		what it was built from
#
set -eu

LIBEVENT=2.1.13-stable
LIBEVENT_SHA256=f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c
MSYS2_MIRROR=${MSYS2_MIRROR:-https://repo.msys2.org}

# The MSYS2 packages, one per line: name, version, then the SHA-256 of the
# x86_64 and of the aarch64 package. When MSYS2 drops a version, take the new
# one and its hashes from the package database (mingw/clang64/clang64.db).
PACKAGES="
gettext-runtime 1.0-1 6f22a64727816c9d9c8289bac9493a3c50691da678de22489d0545114568bb90 b5364a7c78cc4b73273a4a28e07e3c6d9cc8ec0ce269527409d944ab1c8f5a70
libiconv 1.19.1-1 8d16ca846553838f36ea4098dc543e0261bc248f77228d6765f3419a2dfd48da 71091b7681d3e94820422793a8c23b612d52b1a858615d95acbb389cd3dd7206
libsystre 1.0.2-3 0158a1f32f17d8b68ad7f813df41dfbd453d7120c078326f5a4a328fb7eb1d4a 732f53a5976ab9a6f33c1087e449d84f6f244dbf9c656c2ebfb5617dcb2e1832
libtre 0.9.0-2 ce8b27b32545029dd072fb481ae0427f3b8ef34128f9a6b9c12fdbd1c85f5c47 ced17adfcbeb9c13daa4f91ad43b5569e715a3ee68c970bb1a5565d464a79bf9
libutf8proc 2.12.0-1 431798c38fce17ab120e2e904f64169e1aa86ff4024ff785597cbd7d30529920 6922ddaf06a78284a3118e40cd227f7bf9639a65c25fb36774971a5da7896ab0
"

arch=${1:-}
case "$arch" in
x86_64)		env=clang64; pfx=mingw-w64-clang-x86_64 ;;
aarch64)	env=clangarm64; pfx=mingw-w64-clang-aarch64 ;;
*)		echo "usage: $0 x86_64|aarch64 [directory]" >&2; exit 1 ;;
esac
case "$MSYS2_MIRROR" in
https://*|file://*)	;;
*)	echo "MSYS2_MIRROR must be https:// or file://" >&2; exit 1 ;;
esac
host=$arch-w64-mingw32
[ -f tmux.h ] && [ -d win32 ] || { echo "run from the top of tmux" >&2; exit 1; }
command -v "$host-clang" >/dev/null || { echo "no $host-clang on PATH" >&2; exit 1; }

src=$(pwd)
mkdir -p "${2:-build-$arch}"
out=$(cd "${2:-build-$arch}" && pwd)
case "$src$out" in
*[[:space:]]*)	echo "no spaces in the source or build path, please" >&2; exit 1 ;;
esac
deps=$out/deps
mkdir -p "$deps/cache" "$deps/msys2" "$out/licences"

sha256() {
	if command -v sha256sum >/dev/null; then
		sha256sum "$1" | cut -d' ' -f1
	else
		shasum -a 256 "$1" | cut -d' ' -f1
	fi
}
fetch() { # url file sha256
	if [ ! -f "$2" ] || [ "$(sha256 "$2")" != "$3" ]; then
		curl -sSLf --retry 3 -o "$2.tmp" "$1"
		got=$(sha256 "$2.tmp")
		if [ "$got" != "$3" ]; then
			echo "$1: SHA-256 is $got, not $3" >&2
			exit 1
		fi
		mv "$2.tmp" "$2"
	fi
}

echo "tmux commit $(git -C "$src" rev-parse HEAD 2>/dev/null || echo unknown)" \
    >"$out/VERSIONS"
echo "toolchain: $("$host-clang" --version | head -1)" >>"$out/VERSIONS"

# The MSYS2 packages.
rm -rf "$deps/msys2" && mkdir -p "$deps/msys2"
echo "$PACKAGES" | while read -r name version x86_64 aarch64; do
	[ -n "$name" ] || continue
	if [ "$arch" = x86_64 ]; then sum=$x86_64; else sum=$aarch64; fi
	file=$pfx-$name-$version-any.pkg.tar.zst
	fetch "$MSYS2_MIRROR/mingw/$env/$file" "$deps/cache/$file" "$sum"
	tar -xf "$deps/cache/$file" -C "$deps/msys2" --exclude .BUILDINFO \
	    --exclude .MTREE --exclude .PKGINFO --exclude .INSTALL
	echo "$file sha256:$sum" >>"$out/VERSIONS"
done
m=$deps/msys2/$env

# libevent, static.
tarball=$deps/cache/libevent-$LIBEVENT.tar.gz
fetch "https://github.com/libevent/libevent/releases/download/release-$LIBEVENT/libevent-$LIBEVENT.tar.gz" \
    "$tarball" "$LIBEVENT_SHA256"
echo "libevent-$LIBEVENT.tar.gz sha256:$LIBEVENT_SHA256" >>"$out/VERSIONS"
if [ ! -f "$deps/libevent/lib/libevent_core.a" ]; then
	rm -rf "$deps/libevent-build" && mkdir -p "$deps/libevent-build"
	tar -xzf "$tarball" -C "$deps/libevent-build" --strip-components 1
	(
		cd "$deps/libevent-build"
		./configure --host="$host" --prefix="$deps/libevent" \
		    --disable-shared --enable-static --disable-openssl \
		    --disable-samples --disable-libevent-regress \
		    --disable-debug-mode >configure.log 2>&1 ||
		    { tail -20 configure.log; exit 1; }
		make -j"${JOBS:-2}" >make.log 2>&1 || { tail -20 make.log; exit 1; }
		make install >install.log 2>&1
	)
fi

# tmux.
[ -f configure ] && [ configure -nt configure.ac ] || sh autogen.sh
mkdir -p "$out/tmux" && cd "$out/tmux"
if [ ! -f Makefile ] || [ "$src/configure" -nt Makefile ]; then
	# --define-prefix: the MSYS2 .pc files name /clang64, not where they are.
	PKG_CONFIG="pkg-config --define-prefix --static" \
	PKG_CONFIG_LIBDIR="$deps/libevent/lib/pkgconfig:$m/lib/pkgconfig" \
	CPPFLAGS="-I$m/include" LDFLAGS="-L$m/lib" \
	    "$src/configure" --host="$host" --enable-utf8proc --enable-static \
	    >configure.log 2>&1 || { tail -30 configure.log; exit 1; }
fi
make -j"${JOBS:-2}" >make.log 2>&1 || { tail -30 make.log; exit 1; }
cp tmux.exe "$out/tmux-debug.exe"
"$host-strip" -o "$out/tmux.exe" tmux.exe

# The tests of the layer, built with the same flags against the same objects.
mkvar() { printf '$(info %s)\npv:;@:\n' "$1" | make -s -f Makefile -f - pv; }
flags="$(mkvar '$(DEFS) $(DEFAULT_INCLUDES) $(AM_CPPFLAGS) $(CPPFLAGS)') -I$src/compat -I$src/win32/compat"
flags="$flags -ffile-prefix-map=$src/= -ffile-prefix-map=$out/="
libs=$(mkvar '$(LDFLAGS) $(LIBS)')
# The layer and what configure took from compat/ (LIBOBJS), not tmux itself,
# compiled again without link-time optimisation so the tests link plainly.
mkdir -p "$out/test-obj"
objs=
for c in "$src"/win32/compat/*.c $(mkvar '$(LIBOBJS)' | tr ' ' '\n' |
    sed -n "s|^.*}\\(.*\\)\\\$U\\.o\$|$src/compat/\\1.c|p; s|^compat/\\(.*\\)\\.o\$|$src/compat/\\1.c|p"); do
	case "$c" in
	"$src"/win32/*)	o=$out/test-obj/win32-$(basename "$c" .c).o ;;
	*)		o=$out/test-obj/compat-$(basename "$c" .c).o ;;
	esac
	eval "\"$host-clang\" $flags -O1 -Wno-incompatible-function-pointer-types" \
	    "-c -o \"$o\" \"$c\""
	objs="$objs $o"
done
"$host-windres" -I"$src/win32" -o "$out/test-obj/res.o" "$src/win32/win32.rc"
objs="$objs $out/test-obj/res.o"
for t in "$src"/win32/regress/*-test.c; do
	grep -q win-test.h "$t" || continue
	n=$(basename "$t" .c)
	# The flags have make's quoting (-DPACKAGE_STRING=\"tmux x\"): eval.
	eval "\"$host-clang\" $flags -O1 -Wall -W -Wno-unused-parameter" \
	    "-Wno-incompatible-function-pointer-types -static -s" \
	    "-o \"$out/$n.exe\" \"$t\" $objs $libs"
done

# Licences: tmux's, libevent's and those the MSYS2 packages carry.
cp "$src/COPYING" "$out/licences/tmux.txt"
cp "$deps/libevent-build/LICENSE" "$out/licences/libevent.txt"
echo "$PACKAGES" | while read -r name version x86_64 aarch64; do
	[ -n "$name" ] || continue
	n=0
	for f in "$m/share/licenses/$name"/*; do
		[ -f "$f" ] || continue
		cp "$f" "$out/licences/$name-$(basename "$f").txt"
		n=$((n + 1))
	done
	[ "$n" -gt 0 ] || { echo "no licence found for $name" >&2; exit 1; }
done
tc=$(dirname "$(dirname "$(command -v "$host-clang")")")
[ -f "$tc/LICENSE.TXT" ] && cp "$tc/LICENSE.TXT" "$out/licences/llvm-mingw.txt"
echo "built $out/tmux.exe"
