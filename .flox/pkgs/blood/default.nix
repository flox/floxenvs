{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  fetchFromGitHub,
  makeWrapper,
  patchelf,
  runtimeShell,
  coreutils,
  clang,
  gitMinimal,
  apple-sdk,
}:

let
  versionData = builtins.fromJSON (builtins.readFile ./hashes.json);
  inherit (versionData) version binaries srcHash;

  platformMap = {
    aarch64-darwin = "macos-arm64";
    aarch64-linux = "linux-arm64";
    x86_64-linux = "linux-x86_64";
  };
  platform = stdenv.hostPlatform.system;
  target = platformMap.${platform} or (throw "blood: unsupported system: ${platform}");
  inherit (stdenv.hostPlatform) isDarwin isLinux;

  # Blood links against the SDK of the Mac's own Xcode or Command Line Tools
  # unless SDKROOT is set. Use the one our Clang is built for, so results do
  # not depend on what is installed. A user's own BLOOD_CC picks its own SDK.
  sdkDefault = ''--run '[ -n "''${BLOOD_CC:-}" ] || export SDKROOT="''${SDKROOT:-${apple-sdk.sdkroot}}"' '';

  # Where Linux distributions keep glibc's loader.
  systemLoader =
    if stdenv.hostPlatform.isAarch64 then
      "/lib/ld-linux-aarch64.so.1"
    else
      "/lib64/ld-linux-x86-64.so.2";

  # Blood lets the C code of a fetched package read only headers in standard
  # system folders, or in include, lib/clang and lib64/clang beside the bin
  # folder of BLOOD_CC. Nix keeps each of these headers in its own store path,
  # so put BLOOD_CC in a folder with links to them. The names are Blood's: the
  # kernel's headers take the spare one. (No slot is left for libstdc++, so on
  # Linux C++ code in a fetched package is still refused.)
  ccName = if isLinux then "blood-cc" else "clang";
  headerLinks = ''
    mkdir -p $out/libexec/cc/bin $out/libexec/cc/lib
    ln -s ${lib.getLib clang.cc}/lib/clang $out/libexec/cc/lib/clang
  ''
  + lib.optionalString isLinux ''
    mkdir -p $out/libexec/cc/lib64
    ln -s ${lib.getDev stdenv.cc.libc}/include $out/libexec/cc/include
    ln -s ${stdenv.cc.libc.linuxHeaders}/include $out/libexec/cc/lib64/clang
  '';

  # Only read on Linux, to re-seal std-store (see installPhase).
  source = fetchFromGitHub {
    owner = "anomalyco";
    repo = "blood";
    tag = "v${version}";
    hash = srcHash;
  };
in
stdenvNoCC.mkDerivation {
  pname = "blood";
  inherit version;

  src = fetchurl {
    url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-${target}.tar.gz";
    hash = binaries.${platform};
  };

  # The archive has no top-level directory.
  unpackPhase = ''
    runHook preUnpack
    mkdir source
    tar -xzf $src -C source
    runHook postUnpack
  '';
  sourceRoot = "source";

  nativeBuildInputs = [
    clang
    makeWrapper
  ]
  ++ lib.optionals isLinux [ patchelf ];

  # std-store is sealed against the exact bytes of `blood`: stripping,
  # patching or re-signing after installPhase makes every command fail.
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin $out/libexec
    cp -r . $out/libexec/blood
    ${headerLinks}
    # On Linux, Blood otherwise prefers a libLLVM from the host's /usr/lib,
    # which a Nix-linked process cannot load.
    makeWrapper $out/libexec/blood/blood $out/bin/blood \
      ${lib.optionalString isDarwin sdkDefault} \
      --set-default BLOOD_CC $out/libexec/cc/bin/${ccName}
  ''
  # A script, not a link: Blood looks beside the file a link points to.
  + lib.optionalString isDarwin ''
    printf '#!%s\nexec %s "$@"\n' ${runtimeShell} ${clang}/bin/clang > $out/libexec/cc/bin/clang
    chmod 755 $out/libexec/cc/bin/clang
  ''
  # See ./blood-cc.sh: links programs so they also run without Nix.
  + lib.optionalString isLinux ''
    ${clang}/bin/clang -O2 -fPIC -c ${./glibc-compat.c} -o glibc-compat.o
    ar rcs $out/libexec/glibc-compat.a glibc-compat.o
    install -m755 ${./blood-cc.sh} $out/libexec/cc/bin/blood-cc
    substituteInPlace $out/libexec/cc/bin/blood-cc \
      --subst-var-by bash ${runtimeShell} \
      --subst-var-by cc ${clang}/bin/clang \
      --subst-var-by readelf ${clang.bintools.bintools}/bin/readelf \
      --subst-var-by readlink ${coreutils}/bin/readlink \
      --subst-var-by loader ${systemLoader} \
      --subst-var-by compat $out/libexec/glibc-compat.a \
      --subst-var-by arch ${stdenv.hostPlatform.parsed.cpu.name} \
      --subst-var-by suffixSalt ${clang.suffixSalt}
  ''
  # The release binary asks for /lib/ld-linux-*.so, which NixOS and Flox
  # containers do not have. Point it at glibc, then let the patched
  # compiler seal a new std-store for itself.
  + lib.optionalString isLinux ''
    for exe in blood blood-dev; do
      patchelf --set-interpreter ${stdenv.cc.bintools.dynamicLinker} $out/libexec/blood/$exe
    done
    chmod -R u+w $out/libexec/blood/std-store
    rm -rf $out/libexec/blood/std-store
    cp -r ${source} $NIX_BUILD_TOP/blood-src
    chmod -R u+w $NIX_BUILD_TOP/blood-src
    (
      cd $NIX_BUILD_TOP/blood-src
      # One job: sealing peaks near 1.3 GB, and more with parallel jobs.
      HOME=$NIX_BUILD_TOP/home BLOOD_STD_STORE=0 BLOOD_JOBS=1 BLOOD_CC=${clang}/bin/clang \
        $out/libexec/blood/blood build --std-store $out/libexec/blood/std-store
    )
  ''
  + ''
    runHook postInstall
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [ gitMinimal ];
  installCheckPhase = ''
    runHook preInstallCheck
    export HOME=$NIX_BUILD_TOP/check-home
    mkdir -p $HOME
    $out/bin/blood --version | grep -F "blood ${version} "
    cd $HOME
    $out/bin/blood new hello
    cd hello
    $out/bin/blood test
    $out/bin/blood run | grep -F "hello from hello"
    bash ${./check-c-package.sh} $out/bin/blood
  ''
  # The sandbox has no system loader, so check the portable link with a
  # stand-in path: such a program can be inspected here but not started.
  + lib.optionalString isLinux ''
    touch $HOME/loader
    sed "s|^loader=.*|loader=$HOME/loader|" $out/libexec/cc/bin/blood-cc > $HOME/blood-cc
    chmod +x $HOME/blood-cc
    # stdenv puts an rpath for $out in NIX_LDFLAGS; users have none.
    env -u NIX_LDFLAGS BLOOD_CC=$HOME/blood-cc $out/bin/blood build hello.main -o portable
    readelf -l portable | grep -F "interpreter: $HOME/loader]"
    if grep -q /nix/store portable; then
      echo "a program that needs only glibc still refers to /nix/store"
      exit 1
    fi
    newest=$(readelf -V portable | grep -oE 'GLIBC_2\.[0-9]+' | sort -Vu | tail -1)
    if [ "$newest" != GLIBC_2.34 ]; then
      echo "a simple program needs $newest, not GLIBC_2.34: see glibc-compat.c"
      exit 1
    fi
  ''
  + ''
    runHook postInstallCheck
  '';

  meta = {
    description = "Self-hosting systems language with fast, complete checks";
    homepage = "https://github.com/anomalyco/blood";
    changelog = "https://github.com/anomalyco/blood/releases/tag/v${version}";
    license = lib.licenses.mit;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
    mainProgram = "blood";
    platforms = builtins.attrNames platformMap;
  };
}
