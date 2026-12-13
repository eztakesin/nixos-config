# Desktop applications, language servers and developer tooling for the operator — the Linux port of the
# macOS manifest. Rationale and the opt-in items: https://nixos.ssf.network/reference/packages/. Items the operator must decide
# on are behind `my.features.*` toggles (default off) so the default closure stays lean.
{
  pkgs,
  lib,
  my,
  ...
}: let
  features = my.features or {};
  on = name: features.${name} or false;

  myPython = pkgs.python3.withPackages (
    ps:
      with ps; [
        aiohttp
        numpy
        pylint
        pyyaml
        requests
        toml
        python-lsp-server
        pylsp-mypy
        pyls-isort
        pylsp-rope
        python-lsp-ruff
        ipykernel
        six
        inflect
        mnemonic
      ]
  );

  lsp = with pkgs; [
    bash-language-server
    ccls
    dockerfile-language-server
    fish-lsp
    lua-language-server
    pyright
    stylua
    nil
    # topiary
    eslint
    vscode-langservers-extracted
    yaml-language-server
    yamlfmt
  ];

  cli = with pkgs; [
    myPython
    deno
    go
    nodejs_26
    pnpm
    pipx
    uv
    luarocks
    tree-sitter
    nix-prefetch
    caddy
    mkcert
    rclone
    wget
    rich-cli
    trash-cli
    _7zz
    unar
    ascii-image-converter
    djvulibre
    figlet
    glow
    gnuplot
    imagemagick
    librsvg
    libqalculate
    lolcat
    lynx
    numbat
    pandoc
    pngcrush
    poppler-utils
    w3m
    protonmail-bridge
    claude-code
    codex
    antigravity-cli
    antigravity-ide
    copilot-node-server
    copilot-language-server
    # AI coding agent built for the terminal
    opencode
    # Cursor's agent on the command line (cursor-agent); the Cursor editor itself is programs.cursor (vscode.nix)
    cursor-cli
    code-cursor
  ];

  gui = with pkgs; [
    mpv
    inkscape-with-extensions
    qbittorrent-enhanced
    thunderbird
    wireshark
    xournalpp
    protonmail-desktop
    qalculate-qt
    easylpac
    proton-vpn
    discord
    # AI coding agent desktop client
    opencode-desktop
    # Monitor your system resources and processes
    resources
    # Monitor your CPU, Memory, Disk, Network and GPU usage
    mission-center
    # Highly secure and easy to use OTP client written in C/GTK that supports both TOTP and HOTP
    otpclient
    # Understand File Permissions
    concessio
    # Check hashes for your files
    collision
    # OCR powered screen-capture tool to capture information instead of images
    normcap
    # File and archive managerFile and archive manager
    peazip
    # Powerful batch renamer for KDE
    krename
    # Pick and format colorsPick and format colors
    eyedropper
    # Checks whether the contrast between two colors meet the WCAG requirements
    contrast
    # Identify any songs in seconds
    mousai
    # Modern GUI video and audio downloader
    ytdownloader
    # Beautiful and lightweight weather app based on Python and GTK4
    mousam
    # A cross-platform iDevice management tool
    idescriptor
    # Python GTK application to view and clean metadata in files, using mat2
    metadata-cleaner
    # Find info about an IP address
    iplookup-gtk
    # Multi-column Fediverse client application for desktop
    fedistar
  ];
in {
  home.packages =
    lsp
    ++ cli
    ++ gui
    ++ lib.optionals (on "zoom") [pkgs.zoom-us]
    ++ lib.optionals (on "java") [pkgs.temurin-bin]
    ++ lib.optionals (on "julia") [pkgs.julia-bin]
    ++ lib.optionals (on "foundry") [pkgs.foundry]
    ++ lib.optionals (on "azure") [pkgs.azure-cli];
}
