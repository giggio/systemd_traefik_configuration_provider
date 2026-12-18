{
  description = "Traefik D-Bus configuration provider";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    fenix = {
      url = "github:nix-community/fenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    naersk = {
      url = "github:nix-community/naersk";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      fenix,
      naersk,
      git-hooks,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = import nixpkgs {
          inherit system;
          overlays = [ fenix.overlays.default ];
        };
        lib = pkgs.lib;

        rustToolchain = pkgs.fenix.complete.withComponents [
          "cargo"
          "clippy"
          "rust-src"
          "rustc"
          "rustfmt"
          "rust-analyzer"
        ];
        rustFiles = "\\.rs$|(^|/)Cargo\\.(toml|lock)$";
        # Installed by the dev shell's hook in whatever clone enters it.
        hooks = git-hooks.lib.${system}.run {
          src = ./.;
          hooks = {
            clippy = {
              enable = true;
              name = "clippy";
              entry = "${rustToolchain}/bin/cargo clippy --all-targets --all-features -- -D warnings";
              files = rustFiles;
              pass_filenames = false;
              language = "system";
            };
            # Formats in place: the commit fails once, and passes after the formatted files are added.
            rustfmt = {
              enable = true;
              name = "rustfmt";
              entry = "${rustToolchain}/bin/cargo fmt";
              files = rustFiles;
              pass_filenames = false;
              language = "system";
            };
            rumdl = {
              enable = true;
              name = "rumdl";
              entry = "${pkgs.rumdl}/bin/rumdl check";
              files = "\\.md$";
              language = "system";
            };
          };
        };

        buildForTarget = import ./cross-build.nix {
          inherit nixpkgs;
          inherit lib;
          inherit system;
          inherit fenix;
          inherit naersk;
        };
      in
      {
        packages = {
          x86_64-gnu = buildForTarget { target = "x86_64-unknown-linux-gnu"; }; # this will link to nix libraries and wont work in any other Linux system
          x86_64 = buildForTarget {
            target = "x86_64-unknown-linux-musl";
            binary_suffix = "x86_64";
          };
          x86_64_test = buildForTarget {
            target = "x86_64-unknown-linux-musl";
            mode = "test";
          };
          x86_64_clippy = buildForTarget {
            target = "x86_64-unknown-linux-musl";
            mode = "clippy";
          };
          aarch64 = buildForTarget {
            target = "aarch64-unknown-linux-musl";
            binary_suffix = "aarch64";
          };
          default =
            pkgs.runCommand "all-outputs" # builds outputs, statically linked
              {
                buildInputs = [
                  self.packages.${system}.x86_64_test
                  self.packages.${system}.x86_64_clippy
                ];
              }
              ''
                mkdir -p $out/bin
                ln -s ${self.packages.${system}.x86_64}/bin/systemd_traefik_configuration_provider $out/bin/systemd_traefik_configuration_provider_x86_64
                ln -s ${
                  self.packages.${system}.aarch64
                }/bin/systemd_traefik_configuration_provider $out/bin/systemd_traefik_configuration_provider_aarch64
              '';
        };
        # e2e needs KVM, e2e-no-kvm is the same test emulated (slower), which is what CI runs
        checks = lib.optionalAttrs (system == "x86_64-linux") {
          e2e = import ./e2e-test.nix {
            inherit pkgs;
            package = self.packages.${system}.x86_64;
          };
          e2e-no-kvm = import ./e2e-test.nix {
            inherit pkgs;
            package = self.packages.${system}.x86_64;
            kvm = false;
          };
        };
        devShells.default = pkgs.mkShell {
          shellHook = hooks.shellHook;
          # the Makefile checks it to know it already runs inside this shell
          TRAEFIK_PROVIDER_DEV_SHELL = "1";
          nativeBuildInputs =
            with pkgs;
            [
              rustToolchain
              cargo-nextest
              rumdl
              yq-go
              gnumake
              zbus-xmlgen
              forgejo-runner
              cachix
            ]
            ++ hooks.enabledPackages;
        };
        formatter = pkgs.nixpkgs-fmt;
      }
    );
}
