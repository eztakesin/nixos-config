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
    # Removed standalone `eslint` CLI from host toolchain (Layer 1 hardening):
    # ESLint executes arbitrary JS inside workspace config files (.eslintrc* /
    # eslint.config.*). Run inside a disposable VM or project `nix develop`.
    # eslint
    vscode-langservers-extracted
    yaml-language-server
    yamlfmt
  ];

  cli = with pkgs; [
    myPython
    # Removed standalone `deno` and `pnpm` from host toolchain (Layer 1 hardening):
    # no workspace project uses deno.json or pnpm-lock.yaml; use a disposable VM
    # or project `nix develop` when needed.
    # deno
    go
    # Retained on host ONLY because Antigravity/Claude/Copilot MCP & LSP servers
    # rely on `node` (do NOT enable conflicting host `node-tripwire` wrappers while
    # those MCP plugins remain active). Install lifecycle hooks are disabled via
    # `NPM_CONFIG_IGNORE_SCRIPTS=true` (shell + systemd user env) and `~/.npmrc`.
    # NOTE: `ignore-scripts` does NOT restrict `npx`, `npm run`, or direct `node`
    # execution — run untrusted JS/Web3 repos strictly inside a disposable VM.
    nodejs_26
    # pnpm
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
    codex
    # AI coding agent built for the terminal
    opencode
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
    # metadata-cleaner
    # Find info about an IP address
    iplookup-gtk
    # Multi-column Fediverse client application for desktop
    fedistar
  ];
  # Proprietary programs whose licences forbid redistribution: omitted whenever `my.features.distributable`
  # is true (the public baseline and `cobalt-dist` / `cobalt-dist-cn`); opted into only on a personal machine
  # via `features.distributable = false;` in git-ignored `my/private.nix`.
  proprietary = with pkgs; [
    claude-code
    antigravity-cli
    antigravity-ide
    copilot-node-server
    copilot-language-server
    # Cursor's agent on the command line (cursor-agent); the Cursor editor itself is programs.cursor (vscode.nix)
    cursor-cli
    discord
  ];
  # Layer 2 integrity audit helper: verifies that NixOS IDE/Electron binaries
  # resolve inside the read-only `/nix/store`, checks extension immutability,
  # and audits writable user auto-exec configs/dirs (MCP + args, per-project
  # ~/.claude.json, hooks, plugins, skills, _npx, recent 7d modifications) for
  # CCCS TA25-0064 (InvisibleFerret) and Blockvora IoCs.
  verifyIdeIntegrity = pkgs.writeShellScriptBin "verify-ide-integrity" ''
    set -u
    FIND=${pkgs.findutils}/bin/find
    GREP=${pkgs.gnugrep}/bin/grep
    READLINK=${pkgs.coreutils}/bin/readlink
    JQ=${pkgs.jq}/bin/jq
    failures=0

    echo "=== [1] Verify IDE / Electron binaries resolve inside read-only /nix/store ==="
    for bin in codium cursor antigravity discord kitty thunderbird mpv; do
      p="$(command -v "$bin" 2>/dev/null || true)"
      if [ -z "$p" ]; then
        echo "[SKIP] $bin not on PATH"
        continue
      fi
      real="$("$READLINK" -f "$p")"
      case "$real" in
        /nix/store/*)
          if [ -w "$real" ] && [ "$(id -u)" -ne 0 ]; then
            echo "[FAIL] $bin ($real) is writable by current user" >&2
            failures=$((failures + 1))
          else
            echo "[OK]   $bin -> $real (immutable /nix/store)"
          fi
          ;;
        *)
          echo "[FAIL] $bin resolved outside /nix/store: $real" >&2
          failures=$((failures + 1))
          ;;
      esac
    done

    echo "=== [2] Check VSCodium extension directory immutability ==="
    if [ -L "$HOME/.vscode-oss/extensions" ]; then
      ext_target="$("$READLINK" -f "$HOME/.vscode-oss/extensions")"
      echo "[OK]   ~/.vscode-oss/extensions -> $ext_target"
    elif [ -e "$HOME/.vscode-oss/extensions" ]; then
      echo "[WARN] ~/.vscode-oss/extensions is a mutable directory (not a /nix/store symlink)" >&2
    fi

    echo "=== [3] Audit writable auto-exec AI / MCP / hooks / plugins / skills / _npx (no secrets printed) ==="
    sig='\bss_inz\b|\bss_eval\b|\bss_upf\b|\bss_upd\b|recursiveHttpUpload|verify-human/5-74|process\.env\.jsbot|BCGZ1\||AppleAccountSync|eslint-runner\.js|vs_cache|02e4f3e7-9442-4f9c-a6f4-4fa136605d1c|138\.226\.247\.154'
    for cfg in \
      "$HOME/.cursor/mcp.json" \
      "$HOME/.cursor/argv.json" \
      "$HOME/.vscode-oss/argv.json" \
      "$HOME/.vscode/argv.json" \
      "$HOME/.gemini/settings.json" \
      "$HOME/.gemini/antigravity/mcp_config.json" \
      "$HOME/.claude/settings.json" \
      "$HOME/.claude/settings.local.json" \
      "$HOME/.claude.json"; do
      [ -f "$cfg" ] || continue
      if "$GREP" -qE "$sig" "$cfg" 2>/dev/null; then
        echo "[ALERT] Suspicious signature in $cfg" >&2
        failures=$((failures + 1))
      else
        echo "[OK]   clean IoC check: $cfg"
      fi
      "$JQ" -r '
        def fmt_srv:
          (.command // .url // "unknown")
          + (if (.args | type) == "array" and (.args | length) > 0 then " " + (.args | map(tostring) | join(" ")) else "" end);
        (if (.mcpServers | type) == "object" then
          .mcpServers | to_entries[] | "       mcpServer: \(.key) -> \(.value | fmt_srv)"
        else empty end),
        (if (.projects | type) == "object" then
          .projects | to_entries[] | .key as $proj |
          (.value.mcpServers // {}) | if type == "object" then
            to_entries[] | "       projectMcp[\($proj)]: \(.key) -> \(.value | fmt_srv)"
          else empty end
        else empty end),
        (if (.hooks | type) == "object" then
          .hooks | to_entries[] | .key as $ev |
          (.value | if type == "array" then .[] else . end) |
          if (type == "object" and (.hooks | type) == "array") then
            .matcher as $m | .hooks[] | "       hook[\($ev)\(if $m then ":" + ($m|tostring) else "" end)]: \(.type // "cmd") -> \(.command // "n/a")"
          elif type == "object" then
            "       hook[\($ev)]: \(.type // "cmd") -> \(.command // "n/a")"
          else
            "       hook[\($ev)]: \(tostring)"
          end
        else empty end)
      ' "$cfg" 2>/dev/null || true
    done

    for autodir in \
      "$HOME/.vscode-oss/extensions" \
      "$HOME/.vscode/extensions" \
      "$HOME/.cursor/extensions" \
      "$HOME/.antigravity-ide/extensions" \
      "$HOME/.claude/plugins" \
      "$HOME/.claude/skills" \
      "$HOME/.config/opencode" \
      "$HOME/.copilot/installed-plugins" \
      "$HOME/.gemini/config/plugins" \
      "$HOME/.gemini/antigravity" \
      "$HOME/.npm/_npx"; do
      [ -e "$autodir" ] || continue
      if [ "$autodir" = "$HOME/.npm/_npx" ] && [ -d "$autodir" ]; then
        echo "[INFO] Active ~/.npm/_npx cached packages:"
        for d in "$autodir"/*; do
          [ -d "$d" ] || continue
          pkgs_list="$("$JQ" -r '(.dependencies // {}) | to_entries | map("\(.key)@\(.value)") | join(", ")' "$d/package.json" 2>/dev/null || echo "unknown")"
          echo "       $(basename "$d"): $pkgs_list"
        done
      fi
      if [ "$autodir" = "$HOME/.gemini/antigravity" ]; then
        hits="$("$FIND" "$autodir" -maxdepth 3 \( -name brain -o -name conversations -o -name implicit -o -name code_tracker -o -name annotations -o -name browser_recordings \) -prune -o -type f -size -2M -exec "$GREP" -IlE "$sig" {} + 2>/dev/null | head -10 || true)"
        recent="$("$FIND" "$autodir" -maxdepth 3 \( -name brain -o -name conversations -o -name implicit -o -name code_tracker -o -name annotations -o -name browser_recordings \) -prune -o -type f -mtime -7 ! -name '*.pb' ! -name '*.log' ! -name '*.sqlite*' ! -name '*.db*' -print 2>/dev/null | head -15 || true)"
      else
        hits="$("$GREP" -rIlE "$sig" "$autodir" 2>/dev/null | head -10 || true)"
        recent="$("$FIND" "$autodir" -maxdepth 4 -type f -mtime -7 ! -name '*.log' ! -name '*.sqlite*' ! -name '*.db*' -print 2>/dev/null | head -15 || true)"
      fi
      if [ -n "$hits" ]; then
        echo "[ALERT] Suspicious signature found under $autodir:" >&2
        printf '%s\n' "$hits" | sed 's/^/       /' >&2
        failures=$((failures + 1))
      else
        echo "[OK]   no CCCS/Blockvora signatures in $autodir"
      fi
      if [ -n "$recent" ]; then
        echo "[INFO] Files modified in last 7d under $autodir:"
        printf '%s\n' "$recent" | sed 's/^/       /'
      fi
    done

    if [ "$failures" -gt 0 ]; then
      echo "verify-ide-integrity detected $failures issue(s)." >&2
      exit 1
    fi
    echo "verify-ide-integrity: all checks passed."
  '';
in {
  # Layer 1 JS/npm hardening: disable npm/pnpm install lifecycle scripts
  # (preinstall/install/postinstall) via environment variables, which take
  # precedence over malicious project `.npmrc` files (npm precedence:
  # CLI flags > ENV vars > project .npmrc > user ~/.npmrc).
  # Exported to BOTH interactive shells (`home.sessionVariables`) and GUI
  # desktop apps (`systemd.user.sessionVariables`, e.g. KDE Plasma / Wayland).
  # Note: does NOT restrict `npx`, `npm run`, or direct `node` execution.
  # Override explicitly only for trusted packages with `--ignore-scripts=false`.
  home.sessionVariables = {
    NPM_CONFIG_IGNORE_SCRIPTS = "true";
    NPM_CONFIG_MIN_RELEASE_AGE = "7";
    NPM_CONFIG_AUDIT = "true";
    PNPM_CONFIG_IGNORE_SCRIPTS = "true";
  };

  systemd.user.sessionVariables = {
    NPM_CONFIG_IGNORE_SCRIPTS = "true";
    NPM_CONFIG_MIN_RELEASE_AGE = "7";
    NPM_CONFIG_AUDIT = "true";
    PNPM_CONFIG_IGNORE_SCRIPTS = "true";
  };

  # Layer 2 automatic login integrity check via immutable `/nix/store` path.
  # Logs to journald (`journalctl --user -u verify-ide-integrity`) and sends a
  # critical desktop notification only if a check fails.
  systemd.user.services.verify-ide-integrity = {
    Unit = {
      Description = "Verify NixOS IDE/Electron immutability and audit writable AI/MCP/plugin directories";
      After = ["graphical-session.target"];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.bash}/bin/bash -c '${verifyIdeIntegrity}/bin/verify-ide-integrity || (${pkgs.libnotify}/bin/notify-send -u critical \"verify-ide-integrity FAILED\" \"Check: journalctl --user -u verify-ide-integrity\"; exit 1)'";
    };
    Install = {
      WantedBy = ["graphical-session.target"];
    };
  };

  # Secondary fallback `~/.npmrc` backed by read-only `/nix/store`. A project
  # `.npmrc` overrides `~/.npmrc`, so the ENV vars above are authoritative.
  home.file.".npmrc".text = ''
    ignore-scripts=true
    min-release-age=7
    audit=true
    fund=false
  '';

  home.packages = lib.filter (lib.meta.availableOn pkgs.stdenv.hostPlatform) (
    lsp
    ++ cli
    ++ gui
    ++ [verifyIdeIntegrity]
    ++ lib.optionals (!(on "distributable")) proprietary
    # Global edition only; the file is absent from the Mainland source tree.
    ++ lib.optionals (!(on "mainland") && builtins.pathExists ./packages-global.nix) (import ./packages-global.nix {inherit pkgs;})
    ++ lib.optionals (on "zoom") [pkgs.zoom-us]
    ++ lib.optionals (on "java") [pkgs.temurin-bin]
    ++ lib.optionals (on "julia") [pkgs.julia-bin]
    ++ lib.optionals (on "foundry") [pkgs.foundry]
    ++ lib.optionals (on "azure") [pkgs.azure-cli]
  );
}
