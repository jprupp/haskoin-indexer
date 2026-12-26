{
  description = "haskoin-indexer built with Nix, for its tests and documentation";

  # The binary cache of the project (README of haskoin-core, "Development").
  # Nix reads it only from the flake itself.
  nixConfig = {
    extra-substituters = [ "https://packages.haskoin.com/nix" ];
    extra-trusted-public-keys = [ "packages.haskoin.com-1:CAHD+6SfMfX9ecXXerqQDPUqBn/xLzjcTqecq9eI/eg=" ];
    # a cache that cannot be reached means a build, not a failure
    fallback = true;
  };

  inputs = {
    # the nixpkgs of haskoin-store's flake, so that both share their builds
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    # lib.haskellFlake, which makes the outputs
    tools.url = "github:jprupp/tools";
    # TEMPORARY, every input below: the owner's libraries come from the
    # commits of their masters that stack.yaml names, because their masters
    # carry changes that no release has (some under the version number of the
    # release on Hackage). When a library is released, take it from its tag
    # (github:jprupp/NAME/vX.Y.Z) and update stack.yaml likewise.
    haskoin-core = {
      url = "github:jprupp/haskoin-core/0ae3a00588f26055862e8fa0a06208f794659b98";
      flake = false;
    };
    haskoin-client = {
      url = "github:jprupp/haskoin-client/bdf288d26e70c0994c2139e332dfd17434b84570";
      flake = false;
    };
    # TEMPORARY: bytewise, from its branch first-release until it is on Hackage.
    bytewise = {
      url = "github:jprupp/bytewise/3fcf66a455f68fe3ec12b117da6f051521039504";
      flake = false;
    };
    # TEMPORARY: sediment, the store of the settled files, from its branch
    # checksums until it is on Hackage; stack.yaml names the same commit.
    sediment = {
      url = "github:jprupp/sediment/3c36421acece6f29bf99c29564f6cacbcb2e1219";
      flake = false;
    };
    secp256k1-haskell = {
      url = "github:jprupp/secp256k1-haskell/da72bd2700a07d8a3e2f3bf43ca09d993c97059f";
      flake = false;
    };
    murmur3 = {
      url = "github:jprupp/murmur3/3d74585a828e3591ceac3085e7be143c2b9950c7";
      flake = false;
    };
    warpy = {
      url = "github:jprupp/warpy/40e9c7b329ac0dc53554bead99d2dfa6b09ffff8";
      flake = false;
    };
    warpy-server = {
      url = "github:jprupp/warpy-server/2441ee1d32fc3ab7dc6f4d5ca5b7a129d5eb97f8";
      flake = false;
    };
    # the benchmarks only
    testbed = {
      url = "github:jprupp/testbed/72d4463689d405a73a798aadb05620a32197803d";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, tools, bytewise, sediment, haskoin-core, haskoin-client, secp256k1-haskell, murmur3, warpy, warpy-server, testbed }:
    tools.lib.haskellFlake {
      inherit nixpkgs;
      name = "haskoin-indexer";
      root = ./.;
      library = [ ./src ./app ./cbits ];
      # and the files of the tests, which they read at run time, from the
      # folder they run in
      tests = [ ./test ];
      perSystem = pkgs:
        let
          hl = pkgs.haskell.lib.compose;
          # The versions come from Hackage by the hash of the release
          # archive: the copy of Hackage's index in nixpkgs is older than
          # some of them.
          hackage = final: pkg: ver: sha256: final.callHackageDirect { inherit pkg ver sha256; } { };
          revised = revision: cabal: hl.overrideCabal { inherit revision; editedCabalFile = cabal; };
        in {
          overlay = final: prev: {
            # tests off: these packages run their own in their CI
            bytewise = final.callCabal2nix "bytewise" bytewise { };
            sediment = hl.dontCheck (final.callCabal2nix "sediment" sediment { });
            haskoin-core = hl.dontCheck (final.callCabal2nix "haskoin-core" haskoin-core { });
            haskoin-client = hl.dontCheck (final.callCabal2nix "haskoin-client" haskoin-client { });
            # cabal2nix takes the C library libsecp256k1 for the old Haskell
            # binding of that name: name it.
            secp256k1-haskell =
              final.callCabal2nix "secp256k1-haskell" secp256k1-haskell { secp256k1 = pkgs.secp256k1; };
            murmur3 = final.callCabal2nix "murmur3" murmur3 { };
            warpy = final.callCabal2nix "warpy" warpy { };
            warpy-server = final.callCabal2nix "warpy-server" warpy-server { };
            testbed = final.callCabal2nix "testbed" testbed { };
            # recv 0.1.4 and later, which package.yaml requires: nixpkgs has 0.1.2
            recv = hl.dontCheck (hackage final "recv" "0.1.4"
              "sha256-IdWyTARIC0o8jdPihho1RxRZmNNr1svrgJ7cSEOjDIE=");
            # time-manager 0.4 and later, which package.yaml requires: nixpkgs
            # has 0.3.2, whose timer edits queue up under load. Warp and its
            # chain below are the versions that accept 0.4 (network-run 0.6.0
            # takes it from its revision 2 only).
            time-manager = hackage final "time-manager" "0.4.2"
              "sha256-tbSqIQWrhEh6rYaKqyRugRNpaBlDkE5xq1/QRLEfIo8=";
            warp = hl.dontCheck (hackage final "warp" "3.4.17"
              "sha256-J6uZtwoJ25G9aJ6IRKu1+Z/m5+4EoI/ZMEtLOScwaCs=");
            network-run = revised "2" "7ab437ee06b989bd8f1db52d8f8d0364001c26d6cfee047c9ac42664964b64ff"
              (hackage final "network-run" "0.6.0" "sha256-1XUy8niuPIdjgoEyx7r9ruAE0EKK9GfjSVygLwUsOP8=");
            http2 = hackage final "http2" "5.4.9" "sha256-mwfT7tLhlLccNe3MRKn/6sJ2MmGogf+7GpT1ntFGAZg=";
            http-semantics = hackage final "http-semantics" "0.4.2"
              "sha256-S/14+gi+H4KTZEAKrx8TJgZgZHgsnFvDbYLG97J1xXs=";
            # http-semantics 0.4.2 needs network >= 3.2.10; nixpkgs has 3.2.9
            network = hackage final "network" "3.2.12.0" "sha256-OLWecRLDgqq9CmlS8XVnNtx/7bU0XWKIVRG8hJFunyQ=";
            tls = hl.dontCheck prev.tls;
          };
          cabalTools = hs: [ hs.hspec-discover ];
          shellLibraries = [ pkgs.secp256k1 pkgs.zlib ];
          shellTools = [ pkgs.pkg-config pkgs.python3 ];
        };
    };
}
