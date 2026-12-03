{
  stdenv,
  lib,
  testers,
  wrapGAppsHook3,
  fetchurl,
  fetchFromGitHub,
  cef-binary,
  cmake,
  ocicl,
  sbcl,
  pkg-config,
  libfixposix,
  libx11,
  wayland,
  wayland-scanner,
  enchant_2,
  gobject-introspection,
  gsettings-desktop-schemas,
  glib-networking,
  gtk3,
  glib,
  gdk-pixbuf,
  cairo,
  pango,
  webkitgtk_4_1,
  openssl,
  sqlite,
  gst_all_1,
  xdg-utils,
  xclip,
  wl-clipboard,
  nix-update-script,
  nixosTests,
  renderer ? null,
}:

let
  # Match the CEF build pinned by Nyxt's upstream AppImage recipe.
  cef = cef-binary.overrideAttrs (
    oldAttrs:
    let
      version = "150.0.22";
      release = "${version}%2Bgc1a097e%2Bchromium-150.0.7871.256";
    in
    {
      inherit version;
      src = fetchurl {
        name = "cef_binary_${version}_linux64_minimal.tar.bz2";
        url = "https://github.com/atlas-engineer/cef/releases/download/${release}/cef_binary_${release}_linux64_minimal.tar.bz2";
        hash = "sha256-1jlkRStDsScsajoohOG2YmiUZiuKENq3YwS9n+bR3qg=";
      };
      meta = oldAttrs.meta // {
        platforms = [ "x86_64-linux" ];
      };
    }
  );
  cefAvailable = lib.meta.availableOn stdenv.hostPlatform cef;
  selectedRenderer =
    if renderer != null then
      renderer
    else if cefAvailable then
      "cef"
    else
      "gtk";
  withCEF = selectedRenderer == "cef";
in
assert lib.assertOneOf "renderer" selectedRenderer [
  "gtk"
  "cef"
];
stdenv.mkDerivation (finalAttrs: {
  pname = "nyxt";
  version = "5.1.0";

  src = fetchFromGitHub {
    owner = "atlas-engineer";
    repo = "nyxt";
    tag = finalAttrs.version;
    hash = "sha256-V7yDhucnR4FyQli9mUCdy8jSKlAmOE2KvEVwX8WHqCY=";
  };

  ociclDeps = fetchurl {
    url = "https://github.com/atlas-engineer/nyxt/releases/download/${finalAttrs.version}/nyxt-${finalAttrs.version}-ocicl.tar.gz";
    hash = "sha256-r4zk5StiRRMb3oiOzoA4JN7f4OWPRf458bvk0pDve6s=";
  };

  nativeBuildInputs = [
    ocicl
    sbcl
    pkg-config
    wayland-scanner
    wrapGAppsHook3
  ]
  ++ lib.optional withCEF cmake;

  # Nyxt's Makefile invokes CMake for cl-cef.
  dontUseCmakeConfigure = true;

  buildInputs = [
    libfixposix
    libx11
    wayland
    # for gappsWrapper
    gobject-introspection
    gsettings-desktop-schemas
    glib-networking
    gtk3
  ]
  ++ lib.optionals (!withCEF) [
    gst_all_1.gstreamer
    gst_all_1.gst-libav
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-plugins-ugly
  ];

  # for cffi
  env.LD_LIBRARY_PATH = lib.makeLibraryPath (
    [
      glib
      gobject-introspection
      gdk-pixbuf
      cairo
      pango
      gtk3
      openssl
      sqlite
      libfixposix
      enchant_2
    ]
    ++ lib.optional (!withCEF) webkitgtk_4_1
  );

  postPatch = ''
    tar -xf "$ociclDeps"
    clipboardDir="ocicl/$(dirname "$(awk -F ', ' '$1 == "cl-clipboard" { print $3; exit }' ocicl.csv)")"
    substituteInPlace "$clipboardDir/makefile" --replace-fail 'CFLAGS ?=' 'CFLAGS +='
  ''
  + lib.optionalString withCEF ''
    cefDir="ocicl/$(dirname "$(awk -F ', ' '$1 == "cl-cef" { print $3; exit }' ocicl.csv)")"
    # Stage the two binaries directly, with their installed RPATHs and symlinked resources.
    substituteInPlace "$cefDir/CMakeLists.txt" \
      --replace-fail 'project(cl-cef LANGUAGES C CXX)' \
        $'project(cl-cef LANGUAGES C CXX)\nset(CMAKE_BUILD_WITH_INSTALL_RPATH TRUE)'
    sed -i '/^[[:space:]]*COPY_FILES(/d' "$cefDir/CMakeLists.txt"
    substituteInPlace "$cefDir/source/lisp/core.lisp" \
      --replace-fail '(asdf:system-relative-pathname :cl-cef "build/cl-cef-helper")' \
        "#P\"$out/lib/nyxt/cef/cl-cef-helper\"" \
      --replace-fail '(asdf:system-relative-pathname :cl-cef "build/")' \
        "#P\"$out/lib/nyxt/cef/\""
    # Use Chromium's user-namespace sandbox with an unprivileged Nix store.
    substituteInPlace source/renderer/cef.lisp \
      --replace-fail "(make-instance 'cef:interface)" \
        "(make-instance 'cef:interface :no-sandbox-p nil :launch-options '(\"--disable-setuid-sandbox\"))"
  '';

  postConfigure = ''
    mkdir "$TMPDIR/ocicl-runtime"
    cp ${ocicl}/share/ocicl/{ocicl-runtime,asdf}.lisp "$TMPDIR/ocicl-runtime/"
    export OCICL_RUNTIME="$TMPDIR/ocicl-runtime/ocicl-runtime.lisp"
    export ASDF_OUTPUT_TRANSLATIONS="$(pwd):$(pwd)"
    export OCICL_LOCAL_ONLY=1
    export XDG_DATA_HOME="$TMPDIR/xdg-data"
    export PREFIX="$out"
    export NYXT_VERSION="$version"
  '';

  preBuild = ''
    make -C "$clipboardDir"
    export CL_CLIPBOARD_LIBRARY="$PWD/$clipboardDir/libcl-clipboard.so"
  ''
  + lib.optionalString withCEF ''
    export CMAKE_BUILD_PARALLEL_LEVEL="$NIX_BUILD_CORES"
  '';

  makeFlags = [
    "NYXT_RENDERER=${selectedRenderer}"
    "--assume-old=ocicl-install"
  ]
  ++ lib.optional withCEF "CEF_ROOT=${cef}";

  buildFlags = [
    "all"
  ];

  installFlags = [ "--assume-old=nyxt" ];

  postInstall = ''
    install -Dm755 "$clipboardDir/libcl-clipboard.so" "$out/lib/libcl-clipboard.so"
  ''
  + lib.optionalString withCEF ''
    cefRuntime="$out/lib/nyxt/cef"
    install -Dm755 -t "$cefRuntime" "$cefDir/build/"{libcl-cef.so,cl-cef-helper}
    ln -s ${cef}/Release/* ${cef}/Resources/* "$cefRuntime/"
  '';

  preFixup = ''
    gappsWrapperArgs+=(--prefix LD_LIBRARY_PATH : "$LD_LIBRARY_PATH")
    gappsWrapperArgs+=(--set-default CL_CLIPBOARD_LIBRARY "$out/lib/libcl-clipboard.so")
    gappsWrapperArgs+=(--prefix PATH : "${
      lib.makeBinPath [
        xdg-utils
        xclip
        wl-clipboard
      ]
    }")
  ''
  + lib.optionalString withCEF ''
    gappsWrapperArgs+=(--set-default CL_CEF_LIBRARY "$out/lib/nyxt/cef/libcl-cef.so")
  '';

  # prevent corrupting core in exe
  dontStrip = true;
  dontPatchELF = true;

  passthru = {
    renderer = selectedRenderer;
    updateScript = nix-update-script { };
    tests = {
      version = testers.testVersion { package = finalAttrs.finalPackage; };
    }
    // lib.optionalAttrs (withCEF || !cefAvailable) {
      inherit (nixosTests) nyxt;
    };
  };

  meta = {
    description = "Infinitely extensible web browser using ${if withCEF then "CEF" else "WebKitGTK"}";
    mainProgram = "nyxt";
    homepage = "https://nyxt.atlas.engineer";
    license = lib.licenses.bsd3;
    maintainers = with lib.maintainers; [
      lewo
      dariof4
      h-yuqi
    ];
    platforms = if withCEF then cef.meta.platforms else lib.platforms.linux;
    sourceProvenance = [
      lib.sourceTypes.fromSource
    ]
    ++ lib.optional withCEF lib.sourceTypes.binaryNativeCode;
  };
})
