{
  lib,
  fetchurl,
  appimageTools,
}: let
  pname = "moonfin";
  version = "3.2.0";

  src = fetchurl {
    url = "https://github.com/Moonfin-Client/Moonfin-Core/releases/download/${version}/Moonfin_Linux_v${version}.AppImage";
    hash = "sha256-1JbG/Xu4RjJTN90dOdg3c2hpZDQXedXtfNghnQj+fMk=";
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
    # The bundled libva (VA-API 1.20) only searches Ubuntu's driver path and
    # cannot load Mesa's radeonsi_drv_video.so, which exports
    # __vaDriverInit_1_24, so mpv silently falls back to software decoding.
    # Drop it so the FHS env's libva (NixOS driver path, current API) is used.
    # Up to 3.1.x it sat in lib/ (libva*.so*), from 3.2.0 in lib/libva/. The
    # glob matching nothing fails the build, so a release that stops bundling
    # it is noticed.
    postExtract = ''
      rm -r $out/lib/libva*
    '';
  };
in
  appimageTools.wrapAppImage {
    # src stays the AppImage so nix-update can bump it; contents is what runs.
    inherit pname version src;
    contents = appimageContents;

    extraPkgs = pkgs: [
      pkgs.harfbuzzFull
      pkgs.libepoxy
      pkgs.libxv
      pkgs.libva
    ];

    extraInstallCommands = ''
      install -Dm0644 ${appimageContents}/org.moonfin.linux.png \
        $out/share/icons/hicolor/512x512/apps/org.moonfin.linux.png

      install -Dm0644 /dev/stdin $out/share/applications/org.moonfin.linux.desktop <<EOF
      [Desktop Entry]
      Type=Application
      Name=Moonfin
      Comment=Jellyfin and Emby media client
      Exec=$out/bin/${pname} %U
      Icon=org.moonfin.linux
      Terminal=false
      Categories=AudioVideo;Video;Player;TV;
      Keywords=Jellyfin;Emby;Media;Video;TV;
      StartupWMClass=org.moonfin.linux
      EOF
    '';

    meta = {
      description = "Enhanced Jellyfin and Emby client";
      homepage = "https://github.com/Moonfin-Client/Moonfin-Core";
      license = lib.licenses.gpl2Only;
      mainProgram = pname;
      platforms = ["x86_64-linux"];
    };
  }
