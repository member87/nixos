{
  inputs,
  pkgs,
  ...
}: {
  imports = [inputs.omp.homeManagerModules.default];

  programs.omp = {
    enable = true;
    # The release binary (pkgs/omp-bin.nix): the flake's package builds about a thousand
    # Rust crates and bun packages from source on every omp update.
    package = pkgs.omp-bin;
    # Activation replaces ~/.omp/agent/config.yml wholesale, so runtime
    # /settings changes not declared here are lost on the next switch.
    settings = {
      setupVersion = 3;
      theme.dark = "dark-gruvbox";
      theme.light = "dark-gruvbox";
      composer.shape = "box";
      dev.autoqaConsent = "denied";
      hideThinkingBlock = true;
    };
  };

  # Skills are pinned in flake.lock; update with `nix flake update skill-impeccable skill-taste skill-mermaid`.
  home.file = {
    ".omp/agent/skills/impeccable".source = "${inputs.skill-impeccable}/.omp/skills/impeccable";
    ".omp/agent/skills/design-taste-frontend".source = "${inputs.skill-taste}/skills/taste-skill";
    ".omp/agent/skills/design-doc-mermaid".source = inputs.skill-mermaid;
  };
}
