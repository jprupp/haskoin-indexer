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
      url = "git+file:///home/jprupp/.cache/haskoin-work/idx-json-pins/haskoin-core?rev=ac53df140028f2b06551447bc00bef2e3730418b";
      flake = false;
    };
    haskoin-client = {
      url = "git+file:///home/jprupp/.cache/haskoin-work/idx-json-pins/haskoin-client?rev=591cccec3b776b8220adb150161b2f72333bfa7c";
      flake = false;
    };
    # TEMPORARY: bytewise, from its branch first-release until it is on Hackage.
    bytewise = {
      url = "git+file:///home/jprupp/.cache/haskoin-work/bytewise-json?rev=b2393f54cc2d92a7cf853f73cbd759fa99cab858";
      flake = false;
    };
    # TEMPORARY: sediment, the store of the settled files, from its branch
    # checksums until it is on Hackage; stack.yaml names the same commit.
    sediment = {
      url = "github:jprupp/sediment/1ae2d9ab852bba64580149525866e7cdf3eadf19";
      flake = false;
    };
    secp256k1-haskell = {
      url = "github:jprupp/secp256k1-haskell/d6d745585d3fd6656b06782eefde4122a318f812";
      flake = false;
    };
    murmur3 = {
      url = "github:jprupp/murmur3/da9625037629036d5673f15426356dda23fb75a1";
      flake = false;
    };
    warpy = {
      url = "git+file:///home/jprupp/.cache/haskoin-work/warpy-json?rev=1275aca7deab76010a8c836c942841052775df29";
      flake = false;
    };
    warpy-server = {
      url = "git+file:///home/jprupp/.cache/haskoin-work/idx-json-pins/warpy-server?rev=32cdfbcb0de94a57096956a5947e2451e82cb2b4";
      flake = false;
    };
    # the benchmarks only
    testbed = {
      url = "github:jprupp/testbed/365615f756d9a3f7bfa3cc22fd786b8ec8286429";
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
            bytewise = hl.dontCheck (final.callCabal2nix "bytewise" bytewise { });
            sediment = hl.dontCheck (final.callCabal2nix "sediment" sediment { });
            haskoin-core = hl.dontCheck (final.callCabal2nix "haskoin-core" haskoin-core { });
            haskoin-client = hl.dontCheck (final.callCabal2nix "haskoin-client" haskoin-client { });
            # cabal2nix takes the C library libsecp256k1 for the old Haskell
            # binding of that name: name it.
            secp256k1-haskell =
              final.callCabal2nix "secp256k1-haskell" secp256k1-haskell { secp256k1 = pkgs.secp256k1; };
            murmur3 = final.callCabal2nix "murmur3" murmur3 { };
            warpy = hl.dontCheck (final.callCabal2nix "warpy" warpy { });
            warpy-server = hl.dontCheck (final.callCabal2nix "warpy-server" warpy-server { });
            testbed = final.callCabal2nix "testbed" testbed { };
            # Warp reads each connection into blocks that recv takes with
            # malloc; vendor/README.md says what this copy changes.
            recv = hl.dontCheck (final.callCabal2nix "recv" ./vendor/recv-0.1.3 { });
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
