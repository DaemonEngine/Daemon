#!/usr/bin/env bash

# Exit on undefined variable and error.
set -u -e -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
WORK_DIR="${PWD}"

# Define DEPS_VERSION, SAIGOSDK_VERSION
versions_out="$(cmake -P "${SCRIPT_DIR}/versions.cmake" 2>&1)"
eval "${versions_out}"

# Package download pages
PKGCONFIG_BASEURL='https://pkg-config.freedesktop.org/releases'
NASM_BASEURL='https://www.nasm.us/pub/nasm/releasebuilds'
ZLIB_BASEURL='https://zlib.net/fossils'
GMP_BASEURL='https://gmplib.org/download/gmp'
NETTLE_BASEURL='https://mirror.cyberbits.eu/gnu/nettle'
CURL_BASEURL='https://curl.se/download'
SDL3_BASEURL='https://www.libsdl.org/release'
GLEW_BASEURL='https://github.com/nigels-com/glew/releases'
# Index: https://download.sourceforge.net/libpng/files/libpng16
PNG_BASEURL='https://sourceforge.net/projects/libpng/files/libpng16'
JPEG_BASEURL='https://github.com/libjpeg-turbo/libjpeg-turbo/releases'
# Index: https://storage.googleapis.com/downloads.webmproject.org/releases/webp/index.html
WEBP_BASEURL='https://storage.googleapis.com/downloads.webmproject.org/releases/webp'
# Index: https://github.com/kcat/openal-soft/releases
OPENAL_BASEURL='https://github.com/kcat/openal-soft'
OGG_BASEURL='https://downloads.xiph.org/releases/ogg'
VORBIS_BASEURL='https://downloads.xiph.org/releases/vorbis'
OPUS_BASEURL='https://downloads.xiph.org/releases/opus'
OPUSFILE_BASEURL='https://downloads.xiph.org/releases/opus'
BOX64_BASEURL='https://api.github.com/repos/ptitSeb/box64/zipball'
NACLSDK_BASEURL='https://dl.unvanquished.net/mirror/storage.googleapis.com/nativeclient-mirror/nacl/nacl_sdk'
# No index.
NACLRUNTIME_BASEURL='https://github.com/DaemonEngine/native_client/archive/refs/tags'
NACLRUNTIME_MSVC_BASEURL='https://github.com/DaemonEngine/native_client/releases'
NCURSES_BASEURL='https://ftpmirror.gnu.org/gnu/ncurses'
WASISDK_BASEURL='https://github.com/WebAssembly/wasi-sdk/releases'
WASMTIME_BASEURL='https://github.com/bytecodealliance/wasmtime/releases'

# Package versions
PKGCONFIG_VERSION=0.29.2
NASM_VERSION=3.02
ZLIB_VERSION=1.3.2
GMP_VERSION=6.3.0
NETTLE_VERSION=4.0
CURL_VERSION=8.23.0
SDL3_VERSION=3.4.20
GLEW_VERSION=2.3.1
PNG_VERSION=1.6.59
JPEG_VERSION=3.2.0
WEBP_VERSION=1.6.0
OPENAL_VERSION=1.25.2
OGG_VERSION=1.3.6
VORBIS_VERSION=1.3.7
OPUS_VERSION=1.6.1
OPUSFILE_VERSION=0.12
BOX64_REVISION='76a690cf67ccdfd45900751873d972954001b12c'
NACLSDK_VERSION=44.0.2403.155
NACLRUNTIME_VERSION=20261026
NCURSES_VERSION=6.6
SCONS_VERSION=4.10.1
WASISDK_VERSION=16.0
WASMTIME_VERSION=2.0.2

log() {
	level="${1}"; shift
	printf '%s: %s\n' "${level}" "${@}" >&2
	[ "${level}" != 'ERROR' ]
}

smart_copy() {
	if ! cp --reflink=auto -P "${@}" 2>/dev/null
	then
		cp -P "${@}"
	fi
}

# Extract an archive into the given subdirectory of the build dir and cd to it
# Usage: extract <filename> <directory>
extract() {
	local archive_file="${1}"; shift
	local extract_dir="${1}"; shift

	local archive_name="$(basename "${archive_file}")"
	log STATUS "Extracting ${archive_name}"

	rm -rf "${extract_dir}"
	mkdir -p "${extract_dir}"
	case "${archive_file}" in
	*.tar.bz2)
		tar xjf "${archive_file}" -C "${extract_dir}"
		;;
	*.tar.xz)
		tar xJf "${archive_file}" -C "${extract_dir}"
		;;
	*.tar.gz|*.tgz)
		tar xzf "${archive_file}" -C "${extract_dir}"
		;;
	*.zip)
		unzip -q -d "${extract_dir}" "${archive_file}"
		;;
	*.cygtar.bz2)
		# Some Windows NaCl SDK packages have incorrect symlinks, so use
		# cygtar to extract them.
		"${SCRIPT_DIR}/cygtar.py" -xjf "${archive_file}" -C "${extract_dir}"
		;;
	*.deb)
		(
			cd "${extract_dir}"
			ar x "${archive_file}"
		)
		local data_archive_file="$(find "${extract_dir}" -type f -name 'data.tar.*')"
		extract "${data_archive_file}" "${extract_dir}/data"
		;;
	*.dmg)
		local dmg_temp_dir="$(mktemp -d)"
		hdiutil attach -mountpoint "${dmg_temp_dir}" "${archive_file}"
		smart_copy -R "${dmg_temp_dir}/." "${extract_dir}/"
		hdiutil detach "${dmg_temp_dir}"
		rmdir "${dmg_temp_dir}"
		;;
	*)
		log ERROR "Unknown archive type for ${archive_name}"
		;;
	esac
	cd "${extract_dir}"
}

download() {
	local tarball_file="${1}"; shift

	while [ ! -f "${tarball_file}" ]; do
		if [ -z "${1:-}" ]
		then
			log ERROR "No more mirror to download ${tarball_file} from"
		fi
		local download_url="${1}"; shift
		log STATUS "Downloading ${download_url}"
		if ! "${CURL}" -R -L --fail -o "${tarball_file}" "${download_url}"
		then
			log WARNING "Failed to download ${download_url}"
			rm -f "${tarball_file}"
		fi
	done
}

# Download a file if it doesn't exist yet, and extract it into the build dir
# Usage: download <filename> <URL> <dir>
download_extract() {
	local extract_dir="${BUILD_DIR}/${1}"; shift
	local our_mirror="https://dl.unvanquished.net/deps/original/${1}"
	local tarball_file="${DOWNLOAD_DIR}/${1}"; shift

	if "${require_theirs}"
	then
		download "${tarball_file}" "${@}"
	elif "${prefer_ours}"
	then
		download "${tarball_file}" "${our_mirror}" "${@}"
	else
		download "${tarball_file}" "${@}" "${our_mirror}"
	fi

	"${download_only}" && return

	extract "${tarball_file}" "${extract_dir}"
}

configure_build() {
	local configure_args=()

	case "${HOST}" in
	native)
		configure_args+=(--prefix="${NATIVE_PREFIX}")
		configure_args+=(--libdir="${NATIVE_PREFIX}/lib")
		;;
	*)
		configure_args+=(--host="${HOST}")
		configure_args+=(--prefix="${PREFIX}")
		configure_args+=(--libdir="${PREFIX}/lib")
		;;
	esac

	if [ "${LIBS_SHARED}" = 'ON' ]
	then
		configure_args+=(--enable-shared)
	else
		configure_args+=(--disable-shared)
	fi

	if [ "${LIBS_STATIC}" = 'ON' ]
	then
		configure_args+=(--enable-static)
	else
		configure_args+=(--disable-static)
	fi

	# Workaround macOS bash limitation.
	if [ -n "${1:-}" ]
	then
		configure_args+=("${@}")
	fi

	./configure \
		"${configure_args[@]}"

	make
	make install
}

cmake_build() {
	local cmake_args=()

	case "${HOST}" in
	native)
		cmake_args+=(-DCMAKE_PREFIX_PATH="${NATIVE_PREFIX}")
		cmake_args+=(-DCMAKE_INSTALL_PREFIX="${NATIVE_PREFIX}")
		;;
	*)
		cmake_args+=(-DCMAKE_PREFIX_PATH="${PREFIX}")
		cmake_args+=(-DCMAKE_INSTALL_PREFIX="${PREFIX}")
		;;
	esac

	case "${PLATFORM}" in
	macos-*)
		cmake_args+=(-DCMAKE_OSX_ARCHITECTURES="${MACOS_ARCH}")
		cmake_args+=(-DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOS_VERSION}")
		;;
	esac

	cmake_args+=(-DCMAKE_C_COMPILER="${CC}")
	cmake_args+=(-DCMAKE_CXX_COMPILER="${CXX}")
	cmake_args+=(-DCMAKE_C_FLAGS="${CFLAGS}")
	cmake_args+=(-DCMAKE_CXX_FLAGS="${CXXFLAGS}")
	cmake_args+=(-DCMAKE_EXE_LINKER_FLAGS="${LDFLAGS}")

	if [ -n "${CMAKE_TOOLCHAIN:-}" ]
	then
		cmake_args+=(-DCMAKE_TOOLCHAIN_FILE="${CMAKE_TOOLCHAIN}")
	fi

	# Such explicit CMAKE_SYSTEM_* setting for cross-compilation
	# and feature detection is required by Opus and JPEG.

	case "${PLATFORM}" in
	windows-*-*)
		local cmake_system_name='Windows'
		;;
	macos-*-*)
		local cmake_system_name='Darwin'
		;;
	linux-*-*)
		local cmake_system_name='Linux'
		;;
	*)
		# Other platforms can build but we need to explicitly
		# set CMAKE_SYSTEM_NAME for CMAKE_CROSSCOMPILING to be set
		# and CMAKE_SYSTEM_PROCESSOR to not be ignored by cmake.
		log ERROR 'Unsupported system for CMake build'
		;;
	esac

	cmake_args+=(-DCMAKE_SYSTEM_NAME="${cmake_system_name}")

	case "${PLATFORM}" in
	*-amd64-*)
		local cmake_system_processor='x86_64'
		;;
	*-i686-*)
		local cmake_system_processor='i386'
		;;
	*-arm64-*)
		local cmake_system_processor='aarch64'
		;;
	*-armhf-*)
		local cmake_system_processor='arm'
		;;
	*)
		log ERROR 'Unsupported architecture for CMake build'
		;;
	esac

	cmake_args+=(-DCMAKE_SYSTEM_PROCESSOR="${cmake_system_processor}")

	# Check for ${@} not being empty to workaround a macOS bash limitation.
	if [ -n "${1:-}" ]
	then
		cmake_args+=("${@}")
	fi

	rm -rf build

	cmake -S . -B build \
		-DCMAKE_BUILD_TYPE='Release' \
		-DBUILD_SHARED_LIBS="${LIBS_SHARED}" \
		"${cmake_args[@]}"

	cmake --build build
	cmake --install build --strip
}

# Build pkg-config, needed for opusfile on macos.
# It is part of the cross-compilation toolchain.
# As a host-mode native dependency it must be provided by the system when cross-compiling.
build_native-pkgconfig() {
	local dir_name="pkg-config-${PKGCONFIG_VERSION}"
	local archive_name="${dir_name}.tar.gz"

	download_extract native-pkgconfig "${archive_name}" \
		"${PKGCONFIG_BASEURL}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	(
		setup_native
		CFLAGS='-Wno-error=int-conversion' \
		configure_build \
		--with-internal-glib
	)
}

# Build NASM, needed for jpeg on macos-amd64.
# It is part of the compilation toolchain.
# As a host-mode native dependency it must be provided by the system when compiling.
build_native-nasm() {
	case "${PLATFORM}" in
	macos-amd64-*)
		local dir_name="nasm-${NASM_VERSION}"
		local archive_name="${dir_name}-macosx.zip"

		download_extract native-nasm "${archive_name}" \
			"${NASM_BASEURL}/${NASM_VERSION}/macosx/${archive_name}"

		"${download_only}" && return

		smart_copy "${dir_name}/nasm" "${NATIVE_PREFIX}/bin"
		;;
	*)
		log ERROR 'Unsupported platform for NASM'
		;;
	esac
}

# Build zlib
build_zlib() {
	# Only the latest zlib version is provided as tar.xz, the
	# older ones in fossils/ folder are only provided as tar.gz.
	local dir_name="zlib-${ZLIB_VERSION}"
	local archive_name="${dir_name}.tar.gz"

	download_extract zlib "${archive_name}" \
		"${ZLIB_BASEURL}/${archive_name}" \
		"https://github.com/madler/zlib/releases/download/v${ZLIB_VERSION}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	case "${PLATFORM}" in
	windows-*-*)
		LOC="${CFLAGS}" make -f win32/Makefile.gcc PREFIX="${HOST}-"
		make -f win32/Makefile.gcc install BINARY_PATH="${PREFIX}/bin" LIBRARY_PATH="${PREFIX}/lib" INCLUDE_PATH="${PREFIX}/include" SHARED_MODE=1
		;;
	*)
		CFLAGS="${CFLAGS} -DZLIB_CONST" \
		cmake_build \
			-DZLIB_BUILD_EXAMPLES=OFF
		;;
	esac
}

# Build GMP
build_gmp() {
	local dir_name="gmp-${GMP_VERSION}"
	local archive_name="${dir_name}.tar.bz2"

	download_extract gmp "${archive_name}" \
		"${GMP_BASEURL}/${archive_name}" \
		"https://ftpmirror.gnu.org/gnu/gmp/${archive_name}" \
		"https://ftp.gnu.org/gnu/gmp/${archive_name}"

	"${download_only}" && return

	case "${PLATFORM}" in
	windows-*-msvc)
		# Configure script gets confused if we override the compiler. Shouldn't
		# matter since gmp doesn't use anything from libgcc.
		local CC_BACKUP="${CC}"
		local CXX_BACKUP="${CXX}"
		unset CC
		unset CXX
		;;
	esac

	local gmp_configure_args=()

	case "${PLATFORM}" in
	macos-*-*)
		# The assembler objects are incompatible with PIE
		gmp_configure_args+=(--disable-assembly)
		;;
	*)
		;;
	esac

	cd "${dir_name}"

	configure_build \
		"${gmp_configure_args[@]}"

	case "${PLATFORM}" in
	windows-*-msvc)
		export CC="${CC_BACKUP}"
		export CXX="${CXX_BACKUP}"
		;;
	esac
}

# Build Nettle
build_nettle() {
	local dir_name="nettle-${NETTLE_VERSION}"
	local archive_name="${dir_name}.tar.gz"

	download_extract nettle "${archive_name}" \
		"${NETTLE_BASEURL}/${archive_name}" \
		"https://ftp.gnu.org/gnu/nettle/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	configure_build \
		--disable-fat \
		--disable-pic
}

# Build cURL
build_curl() {
	local dir_name="curl-${CURL_VERSION}"
	local archive_name="${dir_name}.tar.xz"

	download_extract curl "${archive_name}" \
		"${CURL_BASEURL}/${archive_name}" \
		"https://github.com/curl/curl/releases/download/curl-${CURL_VERSION//./_}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	local curl_cmake_args=(
		-DBUILD_CURL_EXE=OFF
		-DBUILD_EXAMPLES=OFF
		-DBUILD_LIBCURL_DOCS=OFF
		-DBUILD_MISC_DOCS=OFF
		-DBUILD_TESTING=OFF
		-DCURL_BROTLI=OFF
		-DCURL_ZLIB=OFF
		-DCURL_ZSTD=OFF
	)

<<\COMMENT
# To regenerate the disablement, to be done from
# build-*_*/curl/curl-*/build
# after a cmake configure step.

force_off=(
CURL_DISABLE_BINDLOCAL
CURL_DISABLE_HTTP
CURL_DISABLE_INSTALL
CURL_DISABLE_PROXY
CURL_DISABLE_SHA512_256
CURL_DISABLE_SHUFFLE_DNS
CURL_DISABLE_TYPECHECK
)
force_off_pattern="$(echo "^${force_off[@]}$" | sed -e 's/ /$|^/g')"
disable_pattern='^CURL_DISABLE_'
force_on=(
CURL_ENABLE_EXPORT_TARGET
CURL_USE_PKGCONFIG
ENABLE_IPV6
)
force_on_pattern="$(echo "^${force_on[@]}$" | sed -e 's/ /$|^/g')"
enable_pattern='^CURL_ENABLE_|^CURL_USE_|^ENABLE_|^USE_'
cleanup_sed_command='s/=.*//;s/:.*//;s/-ADVANCED.*//'
enable_sed_command='s/^/\t\t-D/;s/$/=ON/'
disable_sed_command='s/^/\t\t-D/;s/$/=OFF/'
printf '\tcurl_cmake_args+=(\n'
(
grep -E "${disable_pattern}" CMakeCache.txt \
| sed -e "${cleanup_sed_command}" \
| sort -u \
| grep -Ev "${force_off_pattern}" \
| sed -e "${enable_sed_command}"
grep -E "${disable_pattern}" CMakeCache.txt \
| sed -e "${cleanup_sed_command}" \
| sort -u \
| grep -E "${force_off_pattern}" \
| sed -e "${disable_sed_command}"
grep -E "${enable_pattern}" CMakeCache.txt \
| sed -e "${cleanup_sed_command}" \
| sort -u \
| grep -Ev "${force_on_pattern}" \
| sed -e "${disable_sed_command}"
grep -E "${enable_pattern}" CMakeCache.txt \
| sed -e "${cleanup_sed_command}" \
| sort -u \
| grep -E "${force_on_pattern}" \
| sed -e "${enable_sed_command}"
) | sort
printf '\t)\n'
COMMENT

	curl_cmake_args+=(
		-DCURL_DISABLE_ALTSVC=ON
		-DCURL_DISABLE_AWS=ON
		-DCURL_DISABLE_BASIC_AUTH=ON
		-DCURL_DISABLE_BEARER_AUTH=ON
		-DCURL_DISABLE_BINDLOCAL=OFF
		-DCURL_DISABLE_COOKIES=ON
		-DCURL_DISABLE_DICT=ON
		-DCURL_DISABLE_DIGEST_AUTH=ON
		-DCURL_DISABLE_DOH=ON
		-DCURL_DISABLE_FILE=ON
		-DCURL_DISABLE_FORM_API=ON
		-DCURL_DISABLE_FTP=ON
		-DCURL_DISABLE_GETOPTIONS=ON
		-DCURL_DISABLE_GOPHER=ON
		-DCURL_DISABLE_HEADERS_API=ON
		-DCURL_DISABLE_HSTS=ON
		-DCURL_DISABLE_HTTP_AUTH=ON
		-DCURL_DISABLE_HTTP=OFF
		-DCURL_DISABLE_HTTPSIG=ON
		-DCURL_DISABLE_IMAP=ON
		-DCURL_DISABLE_INSTALL=OFF
		-DCURL_DISABLE_IPFS=ON
		-DCURL_DISABLE_KERBEROS_AUTH=ON
		-DCURL_DISABLE_LDAP=ON
		-DCURL_DISABLE_LDAPS=ON
		-DCURL_DISABLE_LIBCURL_OPTION=ON
		-DCURL_DISABLE_MIME=ON
		-DCURL_DISABLE_MQTT=ON
		-DCURL_DISABLE_NEGOTIATE_AUTH=ON
		-DCURL_DISABLE_NETRC=ON
		-DCURL_DISABLE_OPENSSL_AUTO_LOAD_CONFIG=ON
		-DCURL_DISABLE_PARSEDATE=ON
		-DCURL_DISABLE_POP3=ON
		-DCURL_DISABLE_PROGRESS_METER=ON
		-DCURL_DISABLE_PROXY=OFF
		-DCURL_DISABLE_RTSP=ON
		-DCURL_DISABLE_SHA512_256=OFF
		-DCURL_DISABLE_SHUFFLE_DNS=OFF
		-DCURL_DISABLE_SMTP=ON
		-DCURL_DISABLE_SOCKETPAIR=ON
		-DCURL_DISABLE_TELNET=ON
		-DCURL_DISABLE_TFTP=ON
		-DCURL_DISABLE_TYPECHECK=OFF
		-DCURL_DISABLE_VERBOSE_STRINGS=ON
		-DCURL_DISABLE_WEBSOCKETS=ON
		-DCURL_ENABLE_EXPORT_TARGET=ON
		-DCURL_ENABLE_NTLM=OFF
		-DCURL_ENABLE_SSL=OFF
		-DCURL_USE_CMAKECONFIG=OFF
		-DCURL_USE_GSASL=OFF
		-DCURL_USE_GSSAPI=OFF
		-DCURL_USE_LIBBACKTRACE=OFF
		-DCURL_USE_LIBPSL=OFF
		-DCURL_USE_LIBSSH2=OFF
		-DCURL_USE_LIBSSH=OFF
		-DCURL_USE_LIBUV=OFF
		-DCURL_USE_MBEDTLS=OFF
		-DCURL_USE_OPENSSL=OFF
		-DCURL_USE_PKGCONFIG=ON
		-DCURL_USE_WOLFSSL=OFF
		-DENABLE_ARES=OFF
		-DENABLE_CURL_MANUAL=OFF
		-DENABLE_DEBUG=OFF
		-DENABLE_IPV6=ON
		-DENABLE_THREADED_RESOLVER=OFF
		-DENABLE_UNIX_SOCKETS=OFF
		-DUSE_ECH=OFF
		-DUSE_HTTPSRR=OFF
		-DUSE_LIBIDN2=OFF
		-DUSE_LIBRTMP=OFF
		-DUSE_MSH3=OFF
		-DUSE_NGHTTP2=OFF
		-DUSE_NGTCP2=OFF
		-DUSE_OPENSSL_QUIC=OFF
		-DUSE_PROXY_HTTP3=OFF
		-DUSE_QUICHE=OFF
		-DUSE_SSLS_EXPORT=OFF
		-DUSE_WIN32_IDN=OFF
	)

	cmake_build \
		"${curl_cmake_args[@]}"
}

# Build SDL3
build_sdl3() {
	local dir_name="SDL3-${SDL3_VERSION}"

	case "${PLATFORM}" in
	windows-*-mingw)
		local archive_name="SDL3-devel-${SDL3_VERSION}-mingw.tar.gz"
		;;
	windows-*-msvc)
		local archive_name="SDL3-devel-${SDL3_VERSION}-VC.zip"
		;;
	macos-*-*)
		local archive_name="SDL3-${SDL3_VERSION}.dmg"
		;;
	*)
		local archive_name="SDL3-${SDL3_VERSION}.tar.gz"
		;;
	esac

	download_extract sdl3 "${archive_name}" \
		"${SDL3_BASEURL}/${archive_name}" \
		"https://github.com/libsdl-org/SDL/releases/download/release-${SDL3_VERSION}/${archive_name}"

	"${download_only}" && return

	case "${PLATFORM}" in
	windows-*-mingw)
		cd "${dir_name}"
		smart_copy -R "${HOST}/." "${PREFIX}/"
		rm "${PREFIX}/lib/libSDL3_test.a"
		rm "${PREFIX}/lib/cmake/SDL3/SDL3testTargets"*.cmake
		;;
	windows-*-msvc)
		cd "${dir_name}"
		mkdir -p "${PREFIX}/SDL3"
		smart_copy -R "cmake/." "${PREFIX}/SDL3/cmake/"
		mkdir -p "${PREFIX}/SDL3/include"
		smart_copy -R "include/SDL3/." "${PREFIX}/SDL3/include/SDL3/"

		case "${PLATFORM}" in
		*-i686-*)
			local sdl3_lib_dir='lib/x86'
			;;
		*-amd64-*)
			local sdl3_lib_dir='lib/x64'
			;;
		*)
			log ERROR 'Unsupported platform for SDL3'
			;;
		esac

		mkdir -p "${PREFIX}/SDL3/${sdl3_lib_dir}"
		smart_copy "${sdl3_lib_dir}/SDL3.lib" "${PREFIX}/SDL3/${sdl3_lib_dir}/"
		smart_copy "${sdl3_lib_dir}/"*.dll "${PREFIX}/SDL3/${sdl3_lib_dir}/"
		;;
	macos-*-*)
		smart_copy -R "SDL3.xcframework/macos-arm64_x86_64/SDL3.framework/." "${PREFIX}/lib/SDL3.framework/"
		;;
	*)
		cd "${dir_name}"

		sdl3_cmake_args=(
			-DSDL_AUDIO=OFF
			-DSDL_CAMERA=OFF
			-DSDL_GPU=OFF
			-DSDL_TEST_LIBRARY=OFF
			-DSDL_X11_XTEST=OFF
		)

		cmake_build \
			"${sdl3_cmake_args[@]}"
		;;
	esac
}

# Build GLEW
build_glew() {
	local dir_name="glew-${GLEW_VERSION}"
	local archive_name="${dir_name}.tgz"

	download_extract glew "${archive_name}" \
		"${GLEW_BASEURL}/download/glew-${GLEW_VERSION}/${archive_name}" \
		"https://downloads.sourceforge.net/project/glew/glew/${GLEW_VERSION}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	local glew_env=(LDFLAGS.EXTRA="${LDFLAGS}")
	local glew_options=(GLEW_DEST="${PREFIX}" CC="${CC}" AR="${AR}" STRIP="${STRIP}")

	case "${PLATFORM}" in
	windows-*-*)
		glew_env+=(CFLAGS.EXTRA="${CFLAGS}")
		glew_options+=(SYSTEM="linux-mingw${BITNESS}" LD="${LD}" AR="${AR}" RANLIB="${RANLIB}")
		;;
	macos-*-*)
		glew_env+=(CFLAGS.EXTRA="${CFLAGS} -dynamic -fno-common")
		glew_options+=(SYSTEM=darwin LD="${CC}")
		;;
	linux-*-*)
		glew_env+=(CFLAGS.EXTRA="${CFLAGS}")
		glew_options+=(LIBDIR="${PREFIX}/lib" LD="${CC}")
		;;
	*)
		log ERROR 'Unsupported platform for GLEW'
		;;
	esac

	# env hack: CFLAGS.EXTRA is populated with some flags, which are sometimess necessary for
	# compilation, in the makefile with +=. If CFLAGS.EXTRA is set on the command line, those
	# += will be ignored. But if it is set via the environment, the two sources are actually
	# concatenated how we would like. Bash doesn't allow variables with a dot so use env.
	# The hack doesn't work on Mac's ancient Make (the env var has no effect), so we have to
	# manually re-add the required flags there.
	case "${PLATFORM}" in
	macos-*-*)
		make "${glew_env[@]}" "${glew_options[@]}"
		make install "${glew_env[@]}" "${glew_options[@]}"
		;;
	*)
		env "${glew_env[@]}" make "${glew_options[@]}"
		env "${glew_env[@]}" make install "${glew_options[@]}"
		;;
	esac

	case "${PLATFORM}" in
	windows-*-*)
		mv "${PREFIX}/lib/glew32.dll" "${PREFIX}/bin/"
		rm "${PREFIX}/lib/libglew32.a"
		smart_copy lib/libglew32.dll.a "${PREFIX}/lib/"
		;;
	macos-*-*)
		install_name_tool -id "@rpath/libGLEW.${GLEW_VERSION}.dylib" "${PREFIX}/lib/libGLEW.${GLEW_VERSION}.dylib"
		;;
	esac
}

# Build PNG
build_png() {
	local dir_name="libpng-${PNG_VERSION}"
	local archive_name="${dir_name}.tar.xz"

	download_extract png "${archive_name}" \
		"${PNG_BASEURL}/${PNG_VERSION}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	configure_build \
		--disable-tests \
		--disable-tools
}

# Build JPEG
build_jpeg() {
	local dir_name="libjpeg-turbo-${JPEG_VERSION}"
	local archive_name="${dir_name}.tar.gz"

	download_extract jpeg "${archive_name}" \
		"${JPEG_BASEURL}/download/${JPEG_VERSION}/${archive_name}"

	"${download_only}" && return

	local jpeg_cmake_args=(-DREQUIRE_SIMD=ON)

	case "${PLATFORM}" in
	*-amd64-*)
		# Ensure NASM is available
		nasm --help >/dev/null
		;;
	*-i686-*)
		# Ensure NASM is available
		nasm --help >/dev/null
		;;
	*-arm64-*)
		jpeg_cmake_args+=(-DNEON_INTRINSICS=ON)
		;;
	*-armhf-*)
		jpeg_cmake_args+=(-DNEON_INTRINSICS=ON)
		;;
	*)
		log ERROR 'Unsupported platform for JPEG'
		;;
	esac

	case "${PLATFORM}" in
	windows-*-*)
		;;
	*)
		# Workaround for: undefined reference to `log10'
		# The CMakeLists.txt file only does -lm if UNIX,
		# but UNIX may not be true on Linux.
		jpeg_cmake_args+=(-DUNIX=True)
		;;
	esac

	cd "${dir_name}"

	# -DHAVE_THREAD_LOCAL=0 overrides the compiler test to avoid the silly thread_local variable,
	# which causes a libwinpthread dependency on Windows.
	cmake_build \
		-DHAVE_THREAD_LOCAL=0 \
		-DENABLE_SHARED="${LIBS_SHARED}" \
		-DENABLE_STATIC="${LIBS_STATIC}" \
		-DWITH_JPEG8=1 \
		-DWITH_TURBOJPEG=0 \
		"${jpeg_cmake_args[@]}"

	rm -r "${PREFIX}/lib/cmake/libjpeg-turbo"
}

# Build WebP
build_webp() {
	local dir_name="libwebp-${WEBP_VERSION}"
	local archive_name="${dir_name}.tar.gz"

	download_extract webp "${archive_name}" \
		"${WEBP_BASEURL}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	# WEBP_LINK_STATIC is ON by default

	cmake_build \
		-DWEBP_BUILD_ANIM_UTILS=OFF \
		-DWEBP_BUILD_CWEBP=OFF \
		-DWEBP_BUILD_DWEBP=OFF \
		-DWEBP_BUILD_EXTRAS=OFF \
		-DWEBP_BUILD_GIF2WEBP=OFF \
		-DWEBP_BUILD_IMG2WEBP=OFF \
		-DWEBP_BUILD_LIBWEBPMUX=OFF \
		-DWEBP_BUILD_VWEBP=OFF \
		-DWEBP_BUILD_WEBPINFO=OFF \
		-DWEBP_BUILD_WEBPMUX=OFF \
		-DWEBP_ENABLE_SIMD=ON \
		-DWEBP_USE_THREAD=OFF
}

# Build OpenAL
build_openal() {
	# On OpenAL website, Windows binaries are on:
	#  https://openal-soft.org/openal-binaries/openal-soft-1.24.3-bin.zip
	# and sources are on:
	#  https://openal-soft.org/openal-releases/openal-soft-1.24.3.tar.bz2

	# But on GitHub Windows binaries are on:
	#   https://github.com/kcat/openal-soft/releases/download/1.24.3/openal-soft-1.24.3-bin.zip
	# and sources are on:
	#   https://github.com/kcat/openal-soft/archive/refs/tags/1.24.3.tar.gz

	# They contain the same content, but GitHub is more reliable so we use the tar.gz archive.
	# We mirror it as openal-soft-1.24.3.tar.gz for convenience.

	# There is no tar.bz2 uploaded to GitHub anymore, so we cannot use GitHub as a mirror
	# for the OpenAL website.

	case "${PLATFORM}" in
	windows-*-*)
		local dir_name="openal-soft-${OPENAL_VERSION}-bin"
		local archive_name="${dir_name}.zip"
		local github_archive_name="${archive_name}"
		local github_subdir='releases/download'
		;;
	*)
		local dir_name="openal-soft-${OPENAL_VERSION}"
		local archive_name="${dir_name}.tar.gz"
		local github_archive_name="${OPENAL_VERSION}.tar.gz"
		local github_subdir='archive/refs/tags'
		;;
	esac

	download_extract openal "${archive_name}" \
		"${OPENAL_BASEURL}/${github_subdir}/${OPENAL_VERSION}/${github_archive_name}"

	"${download_only}" && return

	local openal_cmake_args=(-DALSOFT_EXAMPLES=OFF -DALSOFT_BACKEND_SNDIO=OFF)

	case "${PLATFORM}" in
	*-i686-*|*-amd64-*)
		openal_cmake_args+=(-DALSOFT_CPUEXT_SSE=ON -DALSOFT_REQUIRE_SSE=ON)
		openal_cmake_args+=(-DALSOFT_CPUEXT_SSE2=ON -DALSOFT_REQUIRE_SSE2=ON)
		openal_cmake_args+=(-DALSOFT_CPUEXT_SSE3=ON -DALSOFT_REQUIRE_SSE3=OFF)
		openal_cmake_args+=(-DALSOFT_CPUEXT_SSE4_1=ON -DALSOFT_REQUIRE_SSE4_1=OFF)
		;;
	*-armhf-*|*-arm64-*)
		openal_cmake_args+=(-DALSOFT_CPUEXT_NEON=ON -DALSOFT_REQUIRE_NEON=ON)
		;;
	esac

	case "${PLATFORM}" in
	windows-i686-*)
		local openal_win_dir='Win32'
		;;
	windows-amd64-*)
		local openal_win_dir='Win64'
		;;
	macos-*-*)
		openal_cmake_args+=(-DLIBTYPE=SHARED)
		;;
	*)
		if [ "${LIBS_SHARED}" = 'ON' ]
		then
			openal_cmake_args+=(-DLIBTYPE=SHARED)
		elif [ "${LIBS_STATIC}" = 'ON' ]
		then
			openal_cmake_args+=(-DLIBTYPE=STATIC)
		fi
		;;
	esac

	case "${PLATFORM}" in
	windows-*-*)
		cd "${dir_name}"
		smart_copy -R "include/AL" "${PREFIX}/include"
		smart_copy "libs/${openal_win_dir}/libOpenAL32.dll.a" "${PREFIX}/lib"
		smart_copy "bin/${openal_win_dir}/soft_oal.dll" "${PREFIX}/bin/OpenAL32.dll"
		;;
	*)
		cd "${dir_name}"

		case "${PLATFORM}" in
			macos-*-*)
				sed -e 's/-Werror=function-effects/-Wfunction-effects/' -i.orig CMakeLists.txt
				;;
		esac

		cmake_build \
			-DALSOFT_UTILS=OFF \
			"${openal_cmake_args[@]}"
		;;
	esac

	case "${PLATFORM}" in
	macos-*-*)
		install_name_tool -id "@rpath/libopenal.${OPENAL_VERSION}.dylib" "${PREFIX}/lib/libopenal.${OPENAL_VERSION}.dylib"
		;;
	esac
}

# Build Ogg
build_ogg() {
	local dir_name="libogg-${OGG_VERSION}"
	local archive_name="libogg-${OGG_VERSION}.tar.xz"

	download_extract ogg "${archive_name}" \
		"${OGG_BASEURL}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	# This header breaks the vorbis and opusfile Mac builds
	cat <(echo '#include <stdint.h>') include/ogg/os_types.h > os_types.tmp
	mv os_types.tmp include/ogg/os_types.h

	configure_build
}

# Build Vorbis
build_vorbis() {
	local dir_name="libvorbis-${VORBIS_VERSION}"
	local archive_name="${dir_name}.tar.xz"

	download_extract vorbis "${archive_name}" \
		"${VORBIS_BASEURL}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	case "${PLATFORM}" in
	windows-*-msvc)
		# Workaround a build issue on MinGW:
		# See: https://github.com/microsoft/vcpkg/issues/22990
		# and: https://github.com/microsoft/vcpkg/pull/23761
		ls win32/vorbis.def win32/vorbisenc.def win32/vorbisfile.def \
		| xargs -I{} -P3 sed -e 's/LIBRARY//' -i {}
		;;
	esac

	cmake_build
}

# Build Opus
build_opus() {
	local dir_name="opus-${OPUS_VERSION}"
	local archive_name="${dir_name}.tar.gz"

	download_extract opus "${archive_name}" \
		"${OPUS_BASEURL}/${archive_name}"

	"${download_only}" && return

	local opus_cmake_args=()

	case "${PLATFORM}" in
	windows-*-*)
		# With MinGW, we would get this error:
		# undefined reference to `__stack_chk_guard'
		opus_cmake_args+=(-DOPUS_FORTIFY_SOURCE=OFF -DOPUS_STACK_PROTECTOR=OFF)
		;;
	esac

	# While the PRESUME wording seems to imply that MAY_HAVE (runtime detection)
	# can be set to OFF, it appears that on macos-arm64 we cannot do
	#   -DOPUS_MAY_HAVE_NEON=OFF -DOPUS_PRESUME_NEON=ON
	# so we better enable the MAY_HAVE definitions, at least for includes
	# being done properly, otherwise we get that on macos-arm64:
	# 
	#   src/opus_encoder.c:1110:11: error: 
	#        call to undeclared function 'celt_inner_prod_neon';
	#        ISO C99 and later do not support implicit function
	#        declarations [-Wimplicit-function-declaration]
	#   1110 |    return celt_inner_prod(pcm, pcm, len, arch)/len;
	#        |           ^
	#   celt/arm/pitch_arm.h:53:58: note: 
	#        expanded from macro 'celt_inner_prod'
	#     53 | #   define celt_inner_prod(x, y, N, arch) ((void)(arch), celt_inner_prod_neon(x, y, N))
	#        |                                                          ^
	#
	# Bookworm correctly builds opus with the MAY_HAVE_SSE4_1
	# and MAY_HAVE_AVX2 so we can enable them, but we should
	# not PRESUME them, as we only require SSE and SSE2.
	case "${PLATFORM}" in
	*-i686-*|*-amd64-*)
		opus_cmake_args+=(-DOPUS_X86_MAY_HAVE_SSE=ON -DOPUS_X86_PRESUME_SSE=ON)
		opus_cmake_args+=(-DOPUS_X86_MAY_HAVE_SSE2=ON -DOPUS_X86_PRESUME_SSE2=ON)
		opus_cmake_args+=(-DOPUS_X86_MAY_HAVE_SSE4_1=ON -DOPUS_X86_PRESUME_SSE4_1=OFF)
		opus_cmake_args+=(-DOPUS_X86_MAY_HAVE_AVX2=ON -DOPUS_X86_PRESUME_AVX2=OFF)
		;;
	*-armhf-*|*-arm64-*)
		opus_cmake_args+=(-DOPUS_MAY_HAVE_NEON=ON -DOPUS_PRESUME_NEON=ON)
		;;
	esac

	cd "${dir_name}"

	# Runtime CPU feature detection isn't listed as implemented for macOS but it builds.
	sed -e 's/|FreeBSD/&|Darwin/' -i.orig cmake/OpusFunctions.cmake

	cmake_build \
		-DOPUS_BUILD_PROGRAMS=OFF \
		-DOPUS_BUILD_TESTING=OFF \
		-DOPUS_FLOAT_APPROX=ON \
		"${opus_cmake_args[@]}"
}

# Build OpusFile
build_opusfile() {
	local dir_name="opusfile-${OPUSFILE_VERSION}"
	local archive_name="${dir_name}.tar.gz"

	download_extract opusfile "${archive_name}" \
		"${OPUSFILE_BASEURL}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	# The old configure script doesn't recognize the arm64 prefix.
	HOST="${HOST/arm64-apple/aarch64-apple}" \
	configure_build \
		--disable-http
}

# Build ncurses
build_ncurses() {
	local dir_name="ncurses-${NCURSES_VERSION}"
	local archive_name="${dir_name}.tar.gz"

	download_extract ncurses "${archive_name}" \
		"${NCURSES_BASEURL}/${archive_name}" \
		"https://ftp.gnu.org/pub/gnu/ncurses/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"

	# Brutally disable writing to database
	smart_copy /dev/null misc/run_tic.in
	# Configure terminfo search dirs based on the ones used in Debian. By default it will only look in (only) the install directory.
	configure_build \
		--with-strip-program="${STRIP}" \
		--without-progs \
		--enable-widec \
		--with-terminfo-dirs=/etc/terminfo:/lib/terminfo \
		--with-default-terminfo-dir=/usr/share/terminfo
}

# Build box64
build_box64() {
	local dir_name="ptitSeb-box64-${BOX64_REVISION:0:7}"
	local archive_name="box64-${BOX64_REVISION}.zip"

	download_extract box64 "${archive_name}" \
		"${BOX64_BASEURL}/${BOX64_REVISION}"

	"${download_only}" && return

	cd "${dir_name}"

	local box64_cmake_args=()

	box64_cmake_args+=(-DNO_CONF_INSTALL=ON)
	box64_cmake_args+=(-DNO_LIB_INSTALL=ON)
	box64_cmake_args+=(-DBOX32=OFF)

	case "${PLATFORM}" in
	*-arm64-*)
		box64_cmake_args+=(-DARM64=ON)
		box64_cmake_args+=(-DARM_DYNAREC=ON)
		;;
	*)
		log ERROR 'Unsupported architecture for box64'
		;;
	esac

	cmake_build \
		"${box64_cmake_args[@]}"

	smart_copy "${PREFIX}/bin/box64" "${PREFIX}/box64"
}

# "Builds" (downloads) the WASI SDK
build_wasisdk() {
	case "${PLATFORM}" in
	windows-*-*)
		local WASISDK_PLATFORM=mingw
		;;
	macos-*-*)
		local WASISDK_PLATFORM=macos
		;;
	linux-*-*)
		local WASISDK_PLATFORM=linux
		;;
	esac
	case "${PLATFORM}" in
	*-amd64-*)
		;;
	*)
		log ERROR "wasi doesn't have release for ${PLATFORM}"
		;;
	esac

	local dir_name="wasi-sdk-${WASISDK_VERSION}"
	local archive_name="${dir_name}-${WASISDK_PLATFORM}.tar.gz"
	local WASISDK_VERSION_MAJOR="$(echo "${WASISDK_VERSION}" | cut -f1 -d'.')"

	download_extract wasisdk "${archive_name}" \
		"${WASISDK_BASEURL}/download/wasi-sdk-${WASISDK_VERSION_MAJOR}/${archive_name}"

	"${download_only}" && return

	rm -rf "${PREFIX}/wasi-sdk"
	smart_copy -R "${dir_name}" "${PREFIX}/wasi-sdk"
}

# "Builds" (downloads) wasmtime
build_wasmtime() {
	case "${PLATFORM}" in
	windows-*-*)
		local WASMTIME_PLATFORM=windows
		local ARCHIVE_EXT=zip
		;;
	macos-*-*)
		local WASMTIME_PLATFORM=macos
		local ARCHIVE_EXT=tar.xz
		;;
	linux-*-*)
		local WASMTIME_PLATFORM=linux
		local ARCHIVE_EXT=tar.xz
		;;
	esac
	case "${PLATFORM}" in
	*-amd64-*)
		local WASMTIME_ARCH=x86_64
		;;
	linux-arm64-*|macos-arm64-*)
		local WASMTIME_ARCH=aarch64
		;;
	*)
		log ERROR "wasmtime doesn't have release for ${PLATFORM}"
		;;
	esac

	local dir_name="wasmtime-v${WASMTIME_VERSION}-${WASMTIME_ARCH}-${WASMTIME_PLATFORM}-c-api"
	local archive_name="${folder_name}.${ARCHIVE_EXT}"

	download_extract wasmtime "${archive_name}" \
		"${WASMTIME_BASEURL}/download/v${WASMTIME_VERSION}/${archive_name}"

	"${download_only}" && return

	cd "${dir_name}"
	smart_copy -R 'include/.' "${PREFIX}/include/"
	smart_copy -R 'lib/.' "${PREFIX}/lib/"
}

# Build the PNaCl SDK
build_naclsdk() {
	case "${PLATFORM}" in
	windows-*-*)
		local NACLSDK_PLATFORM=win
		local TAR_EXT=cygtar
		;;
	macos-*-*)
		local NACLSDK_PLATFORM=mac
		local TAR_EXT=tar
		;;
	linux-amd64-*)
		local NACLSDK_PLATFORM=linux
		local TAR_EXT=tar
		;;
	*)
		log ERROR 'Unsupported platform for naclsdk'
		;;
	esac

	local archive_name="naclsdk_${NACLSDK_PLATFORM}-${NACLSDK_VERSION}.${TAR_EXT}.bz2"

	download_extract naclsdk "${archive_name}" \
		"${NACLSDK_BASEURL}/${NACLSDK_VERSION}/naclsdk_${NACLSDK_PLATFORM}.tar.bz2"

	"${download_only}" && return

	case "${PLATFORM}" in
	*)
		smart_copy pepper_*"/toolchain/${NACLSDK_PLATFORM}_x86_newlib/bin/x86_64-nacl-gdb${EXE_EXT}" "${PREFIX}/nacl-gdb${EXE_EXT}"

		rm -rf "${PREFIX}/pnacl"

		patch -d pepper_*"/toolchain/${NACLSDK_PLATFORM}_pnacl/bin/pydir" \
			-p1 < "${SCRIPT_DIR}/naclsdk-pydir-python3.patch" >/dev/null

		smart_copy -R pepper_*"/toolchain/${NACLSDK_PLATFORM}_pnacl" "${PREFIX}/pnacl"
		rm -rf "${PREFIX}/pnacl/bin/"{i686,x86_64}-nacl-*
		rm -rf "${PREFIX}/pnacl/arm-nacl"
		rm -rf "${PREFIX}/pnacl/arm_bc-nacl"
		rm -rf "${PREFIX}/pnacl/docs"
		rm -rf "${PREFIX}/pnacl/i686_bc-nacl"
		rm -rf "${PREFIX}/pnacl/include"
		rm -rf "${PREFIX}/pnacl/x86_64-nacl"
		rm -rf "${PREFIX}/pnacl/x86_64_bc-nacl"
	esac
}

# For linux-arm64
naclruntime_vendor_libc() {
	local libc_target="${1}"

	case "${libc_target}" in
	'linux-armhf')
		# From Trixie
		local glibc_baseurl='http://ftp.cl.debian.org/debian/pool/main/g/glibc'
		local glibc_archive='libc6_2.41-12+deb13u5_armhf.deb'

		local libgcc_baseurl='http://ftp.debian.org/debian/pool/main/g/gcc-14'
		local libgcc_archive='libgcc-s1_14.2.0-19_armhf.deb'

		download_extract debian-glibc-armhf "${glibc_archive}" \
			"${glibc_baseurl}/${glibc_archive}"

		download_extract debian-libgcc-armhf "${libgcc_archive}" \
			"${libgcc_baseurl}/${libgcc_archive}"

		"${download_only}" && return

		local lib_dir="${PREFIX}/nacllibs-linux-armhf"
		mkdir -p "${lib_dir}"
		smart_copy -R \
			"${BUILD_DIR}/debian-glibc-armhf/data/usr/lib/arm-linux-gnueabihf/"{ld-linux-armhf.so.3,libc.so.6} \
			"${BUILD_DIR}/debian-libgcc-armhf/data/usr/lib/arm-linux-gnueabihf/libgcc_s.so.1" \
			"${lib_dir}/."
		patchelf --set-interpreter "nacllibs-linux-armhf/ld-linux-armhf.so.3" "${PREFIX}/nacl_loader-linux-armhf"
		;;
	'linux-box64')
		# From Trixie
		local libgcc_baseurl='http://ftp.debian.org/debian/pool/main/g/gcc-14'
		local libgcc_archive='libgcc-s1_14.2.0-19_amd64.deb'

		download_extract debian-libgcc "${libgcc_archive}" \
			"${libgcc_baseurl}/${libgcc_archive}"

		"${download_only}" && return

		local lib_dir="${PREFIX}/nacllibs-linux-amd64"
		mkdir -p "${lib_dir}"
		smart_copy -R \
			"${BUILD_DIR}/debian-libgcc/data/usr/lib/x86_64-linux-gnu/libgcc_s.so.1" \
			"${lib_dir}/."
		;;
	esac
}

# Tool for building Native Client
build_native-scons() {
	local dir_name="${BUILD_DIR}/scons-venv"
	python3 -m venv "${dir_name}"
	"${dir_name}/bin/pip" install scons=="${SCONS_VERSION}"
	rm -f "${NATIVE_PREFIX}/bin/scons"
	ln -s "${dir_name}/bin/scons" "${NATIVE_PREFIX}/bin/scons"
}

# Saigo SDK must be installed in the current directory for building or stripping the IRT.
# sdk-build.sh can be used to download or build this SDK
build_naclruntime() {
	if ! "${download_only}"; then
		# TODO: better way to detect native platform?
		local detect_out=$("${SCRIPT_DIR}/../cmake/Yokai/Detection/detect" cc | grep '^YOKAI_TARGET_' | tr A-Z a-z)
		eval "${detect_out}"
		NATIVE_SYS="${yokai_target_system_name}-${yokai_target_arch_name}"
	fi

	case "${PLATFORM}" in
	linux-amd64-*|linux-i686-*|linux-armhf-*)
		naclruntime_impl "${PLATFORM}"
		;;
	linux-arm64-*)
		naclruntime_impl linux-armhf-default
		naclruntime_vendor_libc linux-armhf

		naclruntime_impl linux-amd64-default
		naclruntime_vendor_libc linux-box64
		;;
	macos-*-*)
		naclruntime_impl macos-amd64-default
		;;
	windows-amd64-*)
		naclruntime_msvc_impl "${PLATFORM}"
		;;
	windows-i686-*)
		naclruntime_msvc_impl windows-amd64-msvc
		naclruntime_msvc_impl "${PLATFORM}"
		;;
	*)
		log ERROR 'Unsupported platform for naclruntime'
		;;
	esac
}

naclruntime_impl() {
	local nacl_platform="${1}"
	local nacl_system="$(cut -f1 -d- <<< "${nacl_platform}")"
	local nacl_arch="$(cut -f2 -d- <<< "${nacl_platform}")"
	local nacl_target="${nacl_system}-${nacl_arch}"

	case "${nacl_system}" in
	macos)
		local scons_os='mac'
		;;
	windows)
		local scons_os='win'
		;;
	*)
		local scons_os="${nacl_system}"
		;;
	esac

	case "${nacl_arch}" in
	amd64)
		local scons_arch='x86-64'
		;;
	i686)
		local scons_arch='x86-32'
		;;
	armhf)
		local scons_arch='arm'
		;;
	esac

	local dir_name="native_client-${NACLRUNTIME_VERSION}"
	local archive_name="naclruntime_${NACLRUNTIME_VERSION}.tar.gz"

	download_extract naclruntime "${archive_name}" \
		"${NACLRUNTIME_BASEURL}/v${NACLRUNTIME_VERSION}.tar.gz"
	"${download_only}" && return

	cd "${dir_name}"

	local saigo_dir="${WORK_DIR}/saigosdk-${NATIVE_SYS}_${SAIGOSDK_VERSION}"
	(
		# I don't think SCons uses any variables other than PATH, so this is not necessary, but
		# just to be sure...
		"setup_${nacl_platform}"

		scons --mode="opt-${scons_os},nacl_irt" platform="${scons_arch}" \
			--no-clang saigo=1 saigo_newlib_dir="${saigo_dir}" \
			werror=0 sysinfo=0 sel_ldr irt_core

		cp "scons-out/opt-${scons_os}-${scons_arch}/staging/sel_ldr" "${PREFIX}/nacl_loader-${nacl_target}"
		if [ -f "scons-out/opt-linux-${scons_arch}/staging/nacl_helper_bootstrap" ]
		then
			cp "scons-out/opt-linux-${scons_arch}/staging/nacl_helper_bootstrap" "${PREFIX}/nacl_helper_bootstrap-${nacl_target}"
		fi
		"${saigo_dir}/bin/nacl-strip" "scons-out/nacl_irt-${scons_arch}/staging/irt_core.nexe" -o "${PREFIX}/irt_core-${nacl_arch}.nexe"
	)
}

naclruntime_msvc_impl() {
	local nacl_platform="${1}"
	local nacl_system="$(cut -f1 -d- <<< "${nacl_platform}")"
	local nacl_arch="$(cut -f2 -d- <<< "${nacl_platform}")"
	local nacl_target="${nacl_system}-${nacl_arch}"

	local archive_basename="naclruntime-${nacl_target}_${NACLRUNTIME_VERSION}"
	local archive_name="${archive_basename}.zip"

	download_extract naclruntime "${archive_name}" \
		"${NACLRUNTIME_MSVC_BASEURL}/download/v${NACLRUNTIME_VERSION}/${archive_name}"
	"${download_only}" && return

	cp "${archive_basename}/sel_ldr.exe" "${PREFIX}/bin/nacl_loader-${nacl_target}.exe"
	local saigo_dir="${WORK_DIR}/saigosdk-${NATIVE_SYS}_${SAIGOSDK_VERSION}"
	"${saigo_dir}/bin/nacl-strip" "${archive_basename}/irt_core.nexe" -o "${PREFIX}/bin/irt_core-${nacl_arch}.nexe"
}

# Check for DLL dependencies on MinGW stuff. For MSVC platforms this is bad because it should work
# without having MinGW installed. For MinGW platforms it is still bad because it might not work
# when building with different flavors, or newer/older versions.
build_depcheck() {
	"${download_only}" && return

	case "${PLATFORM}" in
	windows-*-*)
		local good=true
		for dll in $(find "${PREFIX}/bin" -type f -name '*.dll'); do
			# https://wiki.unvanquished.net/wiki/MinGW#Built-in_DLL_dependencies
			if objdump -p "${dll}" | grep -oP '(?<=DLL Name: )(libgcc_s|libstdc|libssp|libwinpthread).*'; then
				log WARNING "${dll} depends on above DLLs"
				good=false
			fi
		done
		"${good}" || log ERROR 'Built DLLs depend on MinGW runtime DLLs'
		;;
	*)
		log ERROR 'Unsupported platform for depcheck'
		;;
	esac
}

# The import libraries generated by MinGW seem to have issues, so we use LLVM's version instead.
# So LLVM must be installed, e.g. 'sudo apt install llvm'
build_genlib() {
	"${download_only}" && return

	case "${PLATFORM}" in
	windows-*-msvc)
		mkdir -p "${PREFIX}/def"
		cd "${PREFIX}/def"
		for DLL_A in $(find "${PREFIX}/lib" -type f -name '*.dll.a'); do
			local DLL="$("${HOST}-dlltool" -I "${DLL_A}" 2> /dev/null || echo $(basename ${DLL_A} .dll.a).dll)"
			local DEF="$(basename ${DLL} .dll).def"
			local LIB="$(basename ${DLL_A} .dll.a).lib"

			case "${PLATFORM}" in
			*-i686-*)
				local MACHINE='i386'
				;;
			*-amd64-*)
				local MACHINE='i386:x86-64'
				;;
			*)
				log ERROR 'Unsupported platform for genlib'
				;;
			esac

			# Using gendef from mingw-w64-tools
			gendef "${PREFIX}/bin/${DLL}"

			# Fix some issues with gendef output
			sed -i "s/\(glew.*\)@4@4/\1@4/;s/ov_halfrate_p@0/ov_halfrate_p/" "${DEF}"

			llvm-dlltool -d "${DEF}" -D "$(basename "${DLL}")" -m "${MACHINE}" -l "../lib/${LIB}"
		done
		;;
	*)
		log ERROR 'Unsupported platform for genlib'
		;;
	esac
}

build() {
	for pkg in "${@}"
	do
		cd "${WORK_DIR}"
		log STATUS "Processing target '${pkg}' for ${PLATFORM}"
		"build_${pkg}"
	done
}

list_build() {
	local list_name="${1}"
	local package_list
	eval "package_list=(\${${list_name}_${PLATFORM//-/_}_packages})"
	build "${package_list[@]}"
}

build_base() {
	list_build base
}

build_all() {
	list_build all
}

# Install all the necessary files to the location expected by CMake
build_install() {
	PKG_PREFIX="${WORK_DIR}/${PKG_BASEDIR}"
	rm -rf "${PKG_PREFIX}"
	rsync -a --link-dest="${PREFIX}" "${PREFIX}/" "${PKG_PREFIX}"

	# Ensure existence in case the selected set of deps didn't have these
	mkdir -p "${PKG_PREFIX}/bin"
	mkdir -p "${PKG_PREFIX}/include"
	mkdir -p "${PKG_PREFIX}/lib"
	mkdir -p "${PKG_PREFIX}/lib/cmake"

	# Remove all unneeded files
	rm -rf "${PKG_PREFIX}/man"
	rm -rf "${PKG_PREFIX}/def"
	rm -rf "${PKG_PREFIX}/share"
	rm -rf "${PKG_PREFIX}/lib/pkgconfig"
	find "${PKG_PREFIX}/bin" -not -type d -not -name '*.dll' -not -execdir rm -f -- {} \;
	find "${PKG_PREFIX}/lib" -name '*.la' -execdir rm -f -- {} \;
	find "${PKG_PREFIX}/lib" -name '*.dll.a' -execdir bash -c 'rm -f -- "$(basename "{}" .dll.a).a"' \;
	find "${PKG_PREFIX}/lib" -name '*.dylib' -execdir bash -c 'rm -f -- "$(basename "{}" .dylib).a"' \;

	# Strip libraries
	case "${PLATFORM}" in
	windows-*-mingw)
		find "${PKG_PREFIX}/bin" -name '*.dll' -execdir "${STRIP}" --strip-unneeded -- {} \;
		find "${PKG_PREFIX}/lib" -name '*.a' -execdir "${STRIP}" --strip-unneeded -- {} \;
		;;
	windows-*-msvc)
		find "${PKG_PREFIX}/bin" -name '*.dll' -execdir "${STRIP}" --strip-unneeded -- {} \;
		find "${PKG_PREFIX}/lib" -name '*.a' -execdir rm -f -- {} \;
		find "${PKG_PREFIX}/lib" -name '*.exp' -execdir rm -f -- {} \;

		# Fix import lib paths to use MSVC-style instead of MinGW ones (see 'genlib' target)
		find "${PKG_PREFIX}/lib/cmake" -name '*.cmake' -execdir sed -i -E 's@[.]dll[.]a\b@.lib@g' {} \;
		;;
	linux-*-*)
		find "${PKG_PREFIX}/lib" -name '*.so' -execdir rm -f -- {} \;
		find "${PKG_PREFIX}/lib" -name '*.so.*' -execdir rm -f -- {} \;
		find "${PKG_PREFIX}/lib" -name '*_g.a' -execdir rm -f -- {} \;

		find "${PKG_PREFIX}/lib" -name '*.a' -execdir "${STRIP}" --strip-unneeded -- {} \;
		;;
	macos-*-*)
		find "${PKG_PREFIX}/lib" -name '*.a' -execdir "${STRIP}" -u {} \;
	esac

	case "${PLATFORM}" in
	windows-*-*)
		# CMake looks for libSDL3.a and aborts if missing if this file exists:
		rm -rf "${PKG_PREFIX}/lib/cmake/SDL3/SDL3staticTargets.cmake"
		;;
	esac

	# Remove empty directories
	find "${PKG_PREFIX}/" -mindepth 1 -type d -empty -delete

	# Check for unwanted embedded paths with a couple of exemptions:
	# - Opus's release mode assertions - https://github.com/xiph/opus/issues/399
	# - SDL3 has a small number of renderer backend filenames embedded for some reason
	local good=true
	for f in $(find "${PKG_PREFIX}" -type f -not -name '*libopus*' -not -name 'libSDL3.a'); do
		if grep --with-filename external_deps "${f}"
		then
			good=false
		elif [[ $? != 1 ]]
		then
			exit $? # grep errored
		fi
	done
	"${good}" || log ERROR 'Absolute paths found embedded in install. This may be due to builds with debug symbols or config files that need to be fixed.'
}

# Create a redistributable package for the dependencies
build_package() {
	cd "${WORK_DIR}"
	rm -f "${PKG_TARBALL}"
	local XZ_OPT='-9e'
	case "${PLATFORM}" in
	windows-*-*)
		tar --dereference -cvJf "${PKG_TARBALL}" "${PKG_BASEDIR}"
		;;
	*)
		tar -cvJf "${PKG_TARBALL}" "${PKG_BASEDIR}"
		;;
	esac
}

build_wipe() {
	rm -rf "${BUILD_BASEDIR}/" "${PKG_BASEDIR}/" "${PKG_TARBALL}"
}

build_download() {
	local upstreams=(
		'https://dl.unvanquished.net/deps'
		'https://dl.unvanquished.net/test/deps'
	)

	local mirrors=()
	for upstream in "${upstreams[@]}"
	do
		mirrors+=("${upstream}/${PKG_TARBALL}")
	done

	download "${PKG_TARBALL}" "${mirrors[@]}"

	"${download_only}" && return

	rm -rf "${PKG_BASEDIR}"

	extract "${PKG_TARBALL}" 'download_deps'
	mv "${PKG_BASEDIR}" ..

	cd ..
	rmdir 'download_deps'
}

# Common setup code
common_setup() {
	HOST="${2}"

	"common_setup_${1}"
	common_setup_arch

	if "${GLOBAL_SETUP_ONCE:-true}"
	then
		DOWNLOAD_DIR="${WORK_DIR}/download_cache"
		PKG_BASEDIR="daemondeps-${PLATFORM}_${DEPS_VERSION}"
		PKG_TARBALL="${PKG_BASEDIR}.tar.xz"
		BUILD_BASEDIR="build-${PKG_BASEDIR}"
		BUILD_DIR="${WORK_DIR}/${BUILD_BASEDIR}"
		PREFIX="${BUILD_DIR}/prefix"
		NATIVE_PREFIX="${BUILD_DIR}/native-prefix"

		mkdir -p "${DOWNLOAD_DIR}"
		mkdir -p "${PREFIX}/bin"
		mkdir -p "${PREFIX}/include"
		mkdir -p "${PREFIX}/lib"
		mkdir -p "${NATIVE_PREFIX}/bin"
		mkdir -p "${NATIVE_PREFIX}/include"
		mkdir -p "${NATIVE_PREFIX}/lib"

		PATH="${NATIVE_PREFIX}/bin:${PATH}"

		GLOBAL_SETUP_ONCE='false'
	fi

	PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig:${CROSS_PKG_CONFIG_PATH}"
	CPPFLAGS+=" -I${PREFIX}/include"
	LDFLAGS+=" -L${PREFIX}/lib"

	export PATH
	export PKG_CONFIG PKG_CONFIG_PATH
	export CC CXX LD AR RANLIB STRIP
	export CPPFLAGS CFLAGS CXXFLAGS LDFLAGS
}

common_setup_arch() {
	case "${PLATFORM}" in
	*-amd64-*)
		CFLAGS+=' -march=x86-64 -mcx16'
		CXXFLAGS+=' -march=x86-64 -mcx16'
		;;
	*-i686-*)
		CFLAGS+=' -march=i686 -msse2 -mfpmath=sse'
		CXXFLAGS+=' -march=i686 -msse2 -mfpmath=sse'
		;;
	*-arm64-*)
		CFLAGS+=' -march=armv8-a'
		CXXFLAGS+=' -march=armv8-a'
		;;
	*-armhf-*)
		CFLAGS+=' -march=armv7-a -mfpu=neon'
		CXXFLAGS+=' -march=armv7-a -mfpu=neon'
		;;
	*-native-*)
		;;
	*)
		log ERROR 'Unsupported platform'
		;;
	esac
}

# -D__USE_MINGW_ANSI_STDIO=0 instructs MinGW to *not* use its own implementation
# of printf and instead use the system one. It's bad when MinGW uses its own
# implementation because this can cause extra DLL dependencies.
# The separate implementation exists because Microsoft's implementation at some
# point did not implement certain printf specifiers, in particular %lld (long long).
# Lua does use this one, which results in compiler warnings. But this is OK because
# the Windows build of Lua is only used in developer gamelogic builds, and Microsoft
# supports %lld since Visual Studio 2013. Also we don't build Lua anymore.
common_setup_windows() {
	STRIP="${HOST}-strip"
	LD="${HOST}-ld"
	AR="${HOST}-ar"
	RANLIB="${HOST}-ranlib"
	CFLAGS+=' -D__USE_MINGW_ANSI_STDIO=0'
	CMAKE_TOOLCHAIN="${SCRIPT_DIR}/../cmake/cross-toolchain-mingw${BITNESS}.cmake"
	EXE_EXT='.exe'
}

common_setup_msvc() {
	LIBS_SHARED='ON'
	LIBS_STATIC='OFF'
	CC="${HOST}-gcc"
	CXX="${HOST}-g++"
	# Libtool bug prevents -static-libgcc from being set in LDFLAGS
	CFLAGS+=' -static-libgcc'
	CXXFLAGS+=' -static-libgcc'
	common_setup_windows
}

common_setup_mingw() {
	CC="${HOST}-gcc"
	CXX="${HOST}-g++"
	common_setup_windows
}

common_setup_macos() {
	CC='clang'
	CXX='clang++'
	STRIP='strip'
	CFLAGS+=" -arch ${MACOS_ARCH} -mmacosx-version-min=${MACOS_VERSION}"
	CXXFLAGS+=" -arch ${MACOS_ARCH} -mmacosx-version-min=${MACOS_VERSION}"
	LDFLAGS+=" -arch ${MACOS_ARCH} -mmacosx-version-min=${MACOS_VERSION}"
}

common_setup_linux() {
	CC="${HOST/-unknown-/-}-gcc"
	CXX="${HOST/-unknown-/-}-g++"
	STRIP="${HOST/-unknown-/-}-strip"
	CROSS_PKG_CONFIG_PATH="/usr/lib/${HOST/-unknown-/-}/pkgconfig"
	CFLAGS+=' -fPIC'
	CXXFLAGS+=' -fPIC'
}

common_setup_native() {
	true
}

setup_default() {
	# Require the compiler names to be explicitly hardcoded, we should not inherit them
	# from environment as we heavily cross-compile.
	export CC='false'
	export CXX='false'

	# Set defaults.
	export LD='ld'
	export AR='ar'
	export RANLIB='ranlib'
	export STRIP='strip'
	export PKG_CONFIG='pkg-config'
	export CROSS_PKG_CONFIG_PATH=''

	LIBS_SHARED='OFF'
	LIBS_STATIC='ON'

	EXE_EXT=''

	# Always reset flags, we heavily cross-compile and must not inherit any stray flag
	# from environment.
	export CPPFLAGS=''
	export CFLAGS='-O3 -fPIC'
	export CXXFLAGS='-O3 -fPIC'
	export LDFLAGS='-O3 -fPIC'

	unset BITNESS
	unset MACOS_ARCH
	unset MACOS_VERSION
	unset MACOS_HOST
	unset CMAKE_TOOLCHAIN
}

# Set up environment for 32-bit i686 Windows for Visual Studio (compile all as .dll)
setup_windows-i686-msvc() {
	setup_default
	BITNESS=32
	CFLAGS+=' -mpreferred-stack-boundary=2'
	CXXFLAGS+=' -mpreferred-stack-boundary=2'
	common_setup msvc i686-w64-mingw32
}

# Set up environment for 64-bit amd64 Windows for Visual Studio (compile all as .dll)
setup_windows-amd64-msvc() {
	setup_default
	BITNESS=64
	common_setup msvc x86_64-w64-mingw32
}

# Set up environment for 32-bit i686 Windows for MinGW (compile all as .a)
setup_windows-i686-mingw() {
	setup_default
	BITNESS=32
	common_setup mingw i686-w64-mingw32
}

# Set up environment for 64-bit amd64 Windows for MinGW (compile all as .a)
setup_windows-amd64-mingw() {
	setup_default
	BITNESS=64
	common_setup mingw x86_64-w64-mingw32
}

setup_macos() {
	MACOS_HOST="${MACOS_ARCH}-apple-macos${MACOS_VERSION}"
	common_setup macos "${MACOS_HOST}"
}

# Set up environment for 64-bit amd64 macOS
setup_macos-amd64-default() {
	setup_default
	MACOS_ARCH='x86_64'
	# OpenAL requires 10.14.
	MACOS_VERSION='10.14'
	setup_macos
}

# Set up environment for 64-bit arm64 macOS
setup_macos-arm64-default() {
	setup_default
	MACOS_ARCH='arm64'
	MACOS_VERSION='11.7'
	setup_macos
}

# Set up environment for 32-bit i686 Linux
setup_linux-i686-default() {
	setup_default
	common_setup linux i686-unknown-linux-gnu
}

# Set up environment for 64-bit amd64 Linux
setup_linux-amd64-default() {
	setup_default
	common_setup linux x86_64-unknown-linux-gnu
}

# Set up environment for 32-bit little-endian hard-float arm Linux
setup_linux-armhf-default() {
	setup_default
	common_setup linux arm-unknown-linux-gnueabihf
}

# Set up environment for 64-bit little-endian arm Linux
setup_linux-arm64-default() {
	setup_default
	common_setup linux aarch64-unknown-linux-gnu
}

# Set up environment for native host tools
setup_native() {
	setup_default
	CC='cc'
	CXX='c++'
	PLATFORM='native-native-native'
	common_setup native native
}

base_windows_amd64_msvc_packages='zlib gmp nettle curl sdl3 glew png jpeg webp openal ogg vorbis opus opusfile naclruntime naclsdk depcheck genlib'
all_windows_amd64_msvc_packages="${base_windows_amd64_msvc_packages}"

base_windows_i686_msvc_packages="${base_windows_amd64_msvc_packages}"
all_windows_i686_msvc_packages="${base_windows_amd64_msvc_packages}"

base_windows_amd64_mingw_packages='zlib gmp nettle curl sdl3 glew png jpeg webp openal ogg vorbis opus opusfile naclruntime naclsdk depcheck'
all_windows_amd64_mingw_packages="${base_windows_amd64_mingw_packages}"

base_windows_i686_mingw_packages="${base_windows_amd64_mingw_packages}"
all_windows_i686_mingw_packages="${base_windows_amd64_mingw_packages}"

base_macos_arm64_default_packages='native-pkgconfig native-scons gmp nettle sdl3 glew png jpeg webp openal ogg vorbis opus opusfile naclruntime naclsdk'
all_macos_arm64_default_packages="${base_macos_arm64_default_packages}"

base_macos_amd64_default_packages="native-nasm ${base_macos_arm64_default_packages}"
all_macos_amd64_default_packages="${base_macos_amd64_default_packages}"

base_linux_i686_default_packages='native-scons sdl3 naclruntime'
all_linux_i686_default_packages='native-scons zlib gmp nettle curl sdl3 glew png jpeg webp openal ogg vorbis opus opusfile ncurses naclruntime'

base_linux_amd64_default_packages="${base_linux_i686_default_packages} naclsdk"
all_linux_amd64_default_packages="${all_linux_i686_default_packages} naclsdk"

base_linux_armhf_default_packages='sdl3 naclruntime'
all_linux_armhf_default_packages='zlib gmp nettle curl sdl3 glew png jpeg webp openal ogg vorbis opus opusfile ncurses naclruntime'

base_linux_arm64_default_packages="${base_linux_armhf_default_packages} box64"
all_linux_arm64_default_packages="${all_linux_armhf_default_packages} box64"

all_linux_platforms='linux-amd64-default linux-arm64-default linux-armhf-default linux-i686-default'
all_windows_platforms='windows-amd64-mingw windows-amd64-msvc windows-i686-mingw windows-i686-msvc'
all_macos_platforms='macos-amd64-default macos-arm64-default'
all_platforms="${all_linux_platforms} ${all_windows_platforms} ${all_macos_platforms}"

printHelp() {
	# Please align to 4-space tabs.
	cat >&2 <<-EOF
	usage: $(basename "${BASH_SOURCE[0]}") [OPTION] <PLATFORM> <PACKAGE(S)...>

	Script to build dependencies for platforms which do not provide them

	Options:
	    --download-only only download source packages, do not build them
	    --prefer-ours   attempt to download from unvanquished.net first

	Platforms:
	    ${all_platforms}

	Virtual platforms:
	    linux   ${all_linux_platforms}
	    windows ${all_windows_platforms}
	    macos   ${all_macos_platforms}
	    all     linux windows macos

	Packages:
	    native-pkgconfig native-nasm native-scons zlib gmp nettle curl sdl3 glew png jpeg webp openal ogg vorbis opus opusfile box64 naclruntime naclsdk wasisdk wasmtime

	Virtual packages:
	    base    build packages for pre-built binaries to be downloaded when building the game
	    all     build all supported packages that can possibly be involved in building the game
	    install create a stripped down version of the built packages that CMake can use
	    package create a tarball of the dependencies so they can be distributed
	    wipe    remove products of build process, excepting download cache but INCLUDING installed files. Must be last
	    download
	            download and extract the prebuilt tarball like CMake does
# Set up environment for 64-bit arm64 macOS
setup_macos-arm64-default() {
	setup_default
	MACOS_ARCH='arm64'
	MACOS_VERSION='11.7'
	setup_macos
}
	Packages required for each platform:

	windows-amd64-msvc:
	windows-i686-msvc:
	    base    ${base_windows_amd64_msvc_packages}
	    all     same

	windows-amd64-mingw:
	windows-i686-mingw:
	    base    ${base_windows_amd64_mingw_packages}
	    all     same

	macos-amd64-default:
	macos-armd64-default:
	    base    ${base_macos_amd64_default_packages}
	    all     same

	linux-amd64-default:
	    base    ${base_linux_amd64_default_packages}
	    all     ${all_linux_amd64_default_packages}

	linux-i686-default:
	    base    ${base_linux_i686_default_packages}
	    all     ${all_linux_i686_default_packages}

	linux-arm64-default:
	    base    ${base_linux_arm64_default_packages}
	    all     ${all_linux_arm64_default_packages}

	linux-armhf-default:
	    base    ${base_linux_armhf_default_packages}
	    all     ${all_linux_armhf_default_packages}

	EOF

	exit
}

syntaxError() {
	log ERROR "${1}" || true
	echo >&2
	printHelp
}

download_only='false'
prefer_ours='false'
require_theirs='false'
while [ -n "${1:-}" ]
do
	case "${1-}" in
	--download-only)
		download_only='true'
		shift
		;;
	--prefer-ours)
		prefer_ours='true'
		shift
		;;
	--require-theirs)
		require_theirs='true'
		shift
		;;
	-h|--help)
		printHelp
		;;
	-*)
		syntaxError 'Unknown option'
		;;
	*)
		break
	esac
done

# Usage
if [ "${#}" -lt "1" ]
then
	syntaxError 'Missing platform and package(s)'
elif [ "${#}" -lt "2" ]
then
	syntaxError 'Missing package(s)'
fi

CURL="$(command -v curl)" || log ERROR "Command 'curl' not found"

# Enable parallel build
export CMAKE_BUILD_PARALLEL_LEVEL="$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 1)"
export MAKEFLAGS="-j${CMAKE_BUILD_PARALLEL_LEVEL}"
export SCONSFLAGS="${MAKEFLAGS}"

# Setup platform
platform="${1}"; shift

platform_list=''
case "${platform}" in
all)
	platform_list="${all_platforms}"
	;;
linux)
	platform_list="${all_linux_platforms}"
	;;
windows)
	platform_list="${all_windows_platforms}"
	;;
macos)
	platform_list="${all_macos_platforms}"
	;;
*)
	for known_platform in ${all_platforms}
	do
		if [ "${platform}" = "${known_platform}" ]
		then
			platform_list="${platform}"
			break;
		fi
	done
	if [ -z "${platform_list}" ]
	then
		syntaxError 'Unknown platform'
	fi
	;;
esac

for PLATFORM in ${platform_list}
do (
	"setup_${PLATFORM}"
	build "${@}"
) done
