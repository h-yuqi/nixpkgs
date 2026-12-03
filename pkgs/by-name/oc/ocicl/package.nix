{
  lib,
  stdenv,
  fetchurl,
  sbcl,
  makeWrapper,
  git,
  cacert,
  gmp,
  mpfr,
  testers,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "ocicl";
  version = "2.21.0";

  # The release source archive includes the Lisp systems needed to bootstrap OCICL.
  src = fetchurl {
    url = "https://github.com/ocicl/ocicl/archive/refs/tags/v${finalAttrs.version}.tar.gz";
    hash = "sha256-TtP1R3aNQS95EOPOLRBn+PtCak3mUJTtdIB4t+WTdaU=";
  };

  nativeBuildInputs = [
    sbcl
    makeWrapper
  ];

  buildPhase = ''
    runHook preBuild

    export XDG_CACHE_HOME="$TMPDIR/ocicl-cache"
    sbcl --dynamic-space-size 3072 --no-userinit --non-interactive \
      --load runtime/asdf.lisp \
      --eval '(asdf:initialize-source-registry
                 (list :source-registry
                       (list :directory (uiop:getcwd))
                       (list :tree (uiop:subpathname (uiop:getcwd) "systems/"))
                       :ignore-inherited-configuration))' \
      --eval '(asdf:make :ocicl)'

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    install -Dm755 ocicl "$out/bin/ocicl"

    # SBCL's saved executable loads these libraries when it starts.
    wrapProgram "$out/bin/ocicl" \
      --prefix PATH : "${lib.makeBinPath [ git ]}" \
      --prefix LD_LIBRARY_PATH : "${
        lib.makeLibraryPath [
          gmp
          mpfr
        ]
      }" \
      --set-default SSL_CERT_FILE "${cacert}/etc/ssl/certs/ca-bundle.crt"

    XDG_DATA_HOME="$TMPDIR/ocicl-data" "$out/bin/ocicl" setup
    install -Dm644 "$TMPDIR/ocicl-data/ocicl/ocicl-runtime.lisp" \
      "$out/share/ocicl/ocicl-runtime.lisp"
    install -Dm644 "$TMPDIR/ocicl-data/ocicl/asdf.lisp" \
      "$out/share/ocicl/asdf.lisp"

    runHook postInstall
  '';

  # The SBCL core is appended to the executable.
  dontStrip = true;
  dontPatchELF = true;

  passthru.tests.version = testers.testVersion {
    package = finalAttrs.finalPackage;
    command = ''XDG_DATA_HOME="$TMPDIR" ocicl version'';
  };

  meta = {
    description = "OCI-based ASDF system distribution and management tool for Common Lisp";
    homepage = "https://github.com/ocicl/ocicl";
    changelog = "https://github.com/ocicl/ocicl/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "ocicl";
    maintainers = with lib.maintainers; [ h-yuqi ];
    platforms = lib.platforms.linux;
  };
})
