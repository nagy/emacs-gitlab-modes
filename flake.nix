{
  description = "Emacs modes for GitLab merge requests, work items and CI pipelines";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      # One nixpkgs closure, no duplicates.
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The house Emacs package build, ERT run, lint gate and formatter.
    common.url = "github:nagy/common";
    # The table mode that the list buffers derive from.  nixpkgs holds no
    # such package, so it comes from its own flake; nixpkgs and the other
    # inputs follow ours, so every package is built by one Emacs.
    emacs-list-mode = {
      url = "github:nagy/emacs-list-mode";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.common.follows = "common";
      inputs.flake-parts.follows = "flake-parts";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };
    # Optional buffer URL integration, built by this house too.
    buffer-url = {
      url = "github:nagy/emacs-buffer-url";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.common.follows = "common";
      inputs.flake-parts.follows = "flake-parts";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };
  };

  outputs =
    inputs@{
      flake-parts,
      treefmt-nix,
      common,
      ...
    }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      # The first brings the `treefmt' option, the `formatter' that `nix fmt'
      # runs and the `checks.treefmt' gate; the second the formatter settings;
      # the third `nagy.emacs', which supplies `melpaBuild', the ERT run in the
      # package's check phase, the lint gate and the dev shell.
      imports = [
        treefmt-nix.flakeModule
        common.flakeModules.treefmt
        common.flakeModules.emacs
      ];

      systems = [ "x86_64-linux" ];

      perSystem =
        {
          config,
          pkgs,
          system,
          ...
        }:
        {
          # Name, version, description, licence, homepage and maintainers come
          # from the header of gitlab-modes.el, and the glab store path from the
          # `;; NIX-EMACS-PROGRAM:' annotation above `gitlab-program'.  Nothing
          # here restates them, so the header stays the one source.
          nagy.emacs = {
            enable = true;
            src = ./.;
            name = "gitlab-modes";

            # `Package-Requires' declares magit-section, because the detail
            # modes derive from `magit-section-mode', and list-mode, because
            # the list modes derive from it.  A dependency listed here
            # installs with the package for every user.
            packageRequires = [
              inputs.emacs-list-mode.packages.${system}.default
              pkgs.emacsPackages.magit-section
            ];

            # gitlab-evil.el and gitlab-buffer-url.el are optional: they
            # `require' evil and buffer-url, so the build and the ERT run need
            # those, but the installed package must not pull either into another
            # user's environment.  list-mode repeats here: the wrapper of the
            # dev shell descends into the `elpa' directory of a
            # `buildRequires' package only, so a declared dependency alone is
            # unloadable in `nix develop'.
            buildRequires = [
              pkgs.emacsPackages.evil
              inputs.buffer-url.packages.${system}.default
              inputs.emacs-list-mode.packages.${system}.default
            ];

            # The local Git tests build scratch repositories in a temporary
            # HOME, so the check phase gets the git program and a writable home
            # and the installed package names neither.
            checkInputs = [
              pkgs.git
              pkgs.writableTmpDirAsHomeHook
            ];

            # The package shares the shorter `gitlab-' prefix across every file
            # and the optional Org link file uses `gitlab-org-', so package-lint
            # has to be told both are deliberate.
            lint.prefixes = [
              "gitlab"
              "ol-gitlab"
            ];

            # package-lint assumes online ELPA, so a dependency that resolves
            # from MELPA alone needs a stub entry.  The stub rides
            # `package-initialize', which rebuilds its package state on every
            # call.
            lint.extraEval = [
              ''
                (advice-add (quote package-initialize) :after
                  (lambda (&rest _)
                    (push (cons (quote magit-section) (list (package-desc-create :name (quote magit-section) :version (quote (3 0 0)) :reqs nil :kind (quote single) :archive "stub" :summary "stub"))) package-alist)
                    (push (cons (quote list-mode) (list (package-desc-create :name (quote list-mode) :version (quote (0 1 0)) :reqs nil :kind (quote single) :archive "stub" :summary "stub"))) package-alist)))
              ''
            ];

            # Magit is optional too: gitlab-git.el calls it through
            # `declare-function' and loads it with `require ... nil t', so only
            # the shell carries it.
            devShell.extraPackages = [ pkgs.emacsPackages.magit ];
          };

          # The ERT run lives inside the package build, so the package stays in
          # the gate under the name `nix build .#checks.<system>.default'
          # reaches, which is what the other flakes of this house expose.
          checks.default = config.packages.gitlab-modes;
        };
    };
}
