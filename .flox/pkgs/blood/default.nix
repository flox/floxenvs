{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  fetchFromGitHub,
  makeWrapper,
  patchelf,
  clang,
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
  inherit (stdenv.hostPlatform) isLinux;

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

    # On Linux, Blood otherwise prefers a libLLVM from the host's /usr/lib,
    # which a Nix-linked process cannot load.
    makeWrapper $out/libexec/blood/blood $out/bin/blood \
      --set-default BLOOD_CC ${clang}/bin/clang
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
