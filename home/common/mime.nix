{pkgs, ...}: let
  # The http(s) handler: Spotify links open in the desktop app, which only
  # answers spotify: URIs; everything else goes to Zen. Short links
  # (spotify.link, spotify.app.link) are Branch redirects, followed here to the
  # open.spotify.com URL. Branch only redirects a browser user agent; on desktop
  # it ends on the web player, so the walk stops at the first open.spotify.com
  # hop. Links that don't resolve to app content open in Zen unchanged.
  open-url = pkgs.writeShellApplication {
    name = "open-url";
    runtimeInputs = with pkgs; [curl xdg-utils];
    text = ''
      url=''${1:-}

      # open.spotify.com/[intl-xx/]<kind>/<id>[/...] -> spotify:<kind>:<id>[:...]
      spotify_uri() {
        local path=''${1#*://open.spotify.com/}
        path=''${path%%[?#]*}
        path=''${path#intl-*/}
        path=''${path%/}
        case $path in
          track/* | album/* | playlist/* | artist/* | episode/* | show/* | \
            audiobook/* | chapter/* | user/* | socialsession/*) ;;
          *) return 1 ;;
        esac
        printf 'spotify:%s\n' "''${path//\//:}"
      }

      case $url in
        http://spotify.link/* | https://spotify.link/* | \
          http://spotify.app.link/* | https://spotify.app.link/*)
          next=$url
          for _ in 1 2 3 4 5; do
            next=$(curl -sS -A 'Mozilla/5.0 (X11; Linux x86_64)' --max-time 5 \
              -o /dev/null -w '%{redirect_url}' "$next") || break
            case $next in
              http://open.spotify.com/* | https://open.spotify.com/*)
                uri=$(spotify_uri "$next") && exec xdg-open "$uri"
                break
                ;;
              "") break ;;
            esac
          done
          ;;
        http://open.spotify.com/* | https://open.spotify.com/*)
          uri=$(spotify_uri "$url") && exec xdg-open "$uri"
          ;;
      esac
      exec zen-beta --name zen-beta "$@"
    '';
  };
in {
  home.packages = [open-url];

  xdg.desktopEntries.open-url = {
    name = "Open URL";
    exec = "open-url %u";
    noDisplay = true;
    mimeType = ["x-scheme-handler/http" "x-scheme-handler/https"];
  };

  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "application/xhtml+xml" = "zen-beta.desktop";
      "text/html" = "zen-beta.desktop";
      "text/xml" = "zen-beta.desktop";
      "x-scheme-handler/http" = "open-url.desktop";
      "x-scheme-handler/https" = "open-url.desktop";
      "x-scheme-handler/spotify" = "spotify.desktop";
    };
  };
}
