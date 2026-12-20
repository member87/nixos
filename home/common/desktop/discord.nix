{inputs, ...}: {
  imports = [
    inputs.nixcord.homeModules.nixcord
  ];

  programs.nixcord = {
    enable = true;

    discord.electron = {
      enable = true;
      clientMod = "vencord";
    };

    # Native Phoenix client, runs alongside the Electron one; does not load Vencord.
    discord.phoenix.enable = true;

    config = {
      themeLinks = [
        "https://raw.githubusercontent.com/shvedes/discord-gruvbox/main/gruvbox-dark.theme.css"
      ];
      enabledThemeLinks = [
        "https://raw.githubusercontent.com/shvedes/discord-gruvbox/main/gruvbox-dark.theme.css"
      ];
      frameless = true;

      plugins = {
        hideMedia.enable = true;
        messageLogger.enable = true;
        callTimer.enable = true;
        shikiCodeblocks.enable = true;
        sortFriendRequests.enable = true;
        fakeNitro.enable = true;
      };
    };
  };
}
