# fish — ported from the operator's macOS config: vi mode, colour scheme, Rust-tool aliases, greeting.
# Dropped as macOS-only: Homebrew PATH juggling and Apple-Keychain lookups. Personal YubiKey-only sops
# helpers (`secret-save`, `secret-show`, `secret-clip`, `mnemonic-show`) live in home/modules/sops.nix
# (separate from boot-time sops-nix). zoxide / starship / gpg-agent are wired by their own modules.
{ pkgs, ... }:
{
  programs.fish = {
    enable = true;

    interactiveShellInit = ''
      fish_vi_key_bindings

      # Cursor shapes per vi mode
      set fish_cursor_default block blink
      set fish_cursor_insert line blink
      set fish_cursor_replace_one underscore blink

      # Colour scheme (verbatim)
      set fish_color_normal normal
      set fish_color_command blue
      set fish_color_quote yellow
      set fish_color_redirection cyan --bold
      set fish_color_end green
      set fish_color_error brred
      set fish_color_param cyan
      set fish_color_comment red
      set fish_color_match --background=brblue
      set fish_color_selection white --bold --background=brblack
      set fish_color_search_match bryellow --background=brblack
      set fish_color_history_current --bold
      set fish_color_operator brcyan
      set fish_color_escape brcyan
      set fish_color_cwd green
      set fish_color_cwd_root red
      set fish_color_valid_path --underline
      set fish_color_autosuggestion white
      set fish_color_user brgreen
      set fish_color_host normal
      set fish_color_cancel --reverse
      set fish_pager_color_prefix normal --bold --underline
      set fish_pager_color_progress brwhite --background=cyan
      set fish_pager_color_completion normal
      set fish_pager_color_description B3A06D --italics
      set fish_pager_color_selected_background --reverse

      # kitty shell integration: mark prompt start
      function mark_prompt_start --on-event fish_prompt
          echo -en "\e]133;A\e\\"
      end
    '';

    # Rust alternatives
    shellAliases = {
      ls = "eza --icons";
      ll = "eza -lh --icons --git";
      la = "eza -lah --icons --git";
      lt = "eza --tree --icons --level=2";
      jq = "jaq";
      fzf = "sk";
      du = "dust";
      curl = "xh";
      http = "xh";
      https = "xhs";
      ping = "gping";
      nmap = "rustscan";
      mtr = "trip";
      iftop = "sudo bandwhich";
      tar = "ouch";
      untar = "ouch decompress";
    };

    functions = {
      greeting.body = ''
        set_color -o EEA9A9; date +%T; set_color normal
      '';
      nvim = {
        body = ''
          env NVIM_APPNAME="nvim-Lazyman" command nvim $argv
        '';
        wraps = "nvim";
      };
      repo-preflight = {
        description = "static read-only security check before trusting or running an external repo";
        body = ''
          set -l dir $argv[1]
          if test -z "$dir"
              set dir "."
          end
          if not test -d "$dir"
              echo "repo-preflight: '$dir' is not a directory" >&2
              return 1
          end
          # Pin GNU findutils / grep / gawk explicitly so PATH ordering (e.g. uutils)
          # never alters predicate behavior.
          set -l FIND ${pkgs.findutils}/bin/find
          set -l GREP ${pkgs.gnugrep}/bin/grep
          set -l AWK ${pkgs.gawk}/bin/awk
          echo "=== [1] .vscode / .cursor / .idea auto-exec configs ==="
          $FIND "$dir" -maxdepth 4 \( -path '*/.vscode/*' -o -path '*/.cursor/*' -o -path '*/.idea/*' \) -type f -not -path '*/node_modules/*' -print 2>/dev/null
          for cfg in ($FIND "$dir" -maxdepth 4 \( -path '*/.vscode/settings.json' -o -path '*/.vscode/tasks.json' -o -path '*/.cursor/settings.json' -o -path '*/.cursor/tasks.json' \) -type f -not -path '*/node_modules/*' 2>/dev/null)
              echo "--- FULL CONTENT: $cfg ---"
              cat "$cfg"
              echo ""
          end
          echo "=== [2] .git/config, hooks, .gitmodules, .gitattributes, .husky ==="
          if test -d "$dir/.git"
              $GREP -n -i -E 'fsmonitor|hookspath|sshcommand|\[filter|\[alias|insteadof|helper' "$dir/.git/config" 2>/dev/null
              $FIND "$dir/.git/hooks" -type f ! -name '*.sample' -print 2>/dev/null
          end
          $FIND "$dir" -maxdepth 4 \( -name '.gitmodules' -o -name '.gitattributes' -o -path '*/.husky/*' \) -type f -not -path '*/node_modules/*' -not -path '*/.git/*' -print 2>/dev/null
          echo "=== [3] package.json lifecycle hooks & .npmrc (full content) ==="
          $FIND "$dir" -maxdepth 4 -name package.json -not -path '*/node_modules/*' -exec $GREP -Hn -E '"(preinstall|install|postinstall|prepare|prepublish|prepublishOnly)"' {} + 2>/dev/null
          for npmrc in ($FIND "$dir" -maxdepth 4 -name '.npmrc' -type f -not -path '*/node_modules/*' 2>/dev/null)
              echo "--- FULL CONTENT: $npmrc ---"
              cat "$npmrc"
              echo ""
          end
          echo "=== [4] build / toolchain / container / task-runner / Python hooks ==="
          $FIND "$dir" -maxdepth 4 \( \
              -name 'build.rs' \
              -o -path '*/.cargo/config.toml' \
              -o -path '*/.cargo/config' \
              -o -name '.envrc' \
              -o -path '*/.devcontainer/*' \
              -o -name '.devcontainer.json' \
              -o -name 'Makefile' -o -name 'makefile' -o -name 'GNUmakefile' \
              -o -name 'justfile' -o -name 'Justfile' -o -name '.justfile' \
              -o -name 'setup.py' \
              -o -name '*.pth' \
              -o -name 'sitecustomize.py' \
              -o -name 'usercustomize.py' \
            \) -type f -not -path '*/node_modules/*' -not -path '*/.git/*' -not -path '*/target/*' -print 2>/dev/null
          $FIND "$dir" -maxdepth 4 -name 'Cargo.toml' -not -path '*/node_modules/*' -not -path '*/target/*' -exec $GREP -Hn -E 'proc-macro\s*=\s*true' {} + 2>/dev/null
          $FIND "$dir" -maxdepth 4 -name 'foundry.toml' -not -path '*/node_modules/*' -exec $GREP -Hn -i -E '\bffi\b' {} + 2>/dev/null
          $FIND "$dir" -maxdepth 4 -name 'flake.nix' -not -path '*/node_modules/*' -exec $GREP -Hn -E 'shellHook' {} + 2>/dev/null
          echo "=== [5] long lines (>400 chars) & CCCS TA25-0064 whitespace-padded JS ==="
          $FIND "$dir" -maxdepth 4 -type f \( -name '*.config.*' -o -name '*.js' -o -name '*.cjs' -o -name '*.mjs' -o -name '*.ts' \) -not -path '*/node_modules/*' -not -path '*/.git/*' -not -name '*.min.js' -exec $AWK 'length($0) > 400 {print FILENAME ": line " FNR ": " length($0) " chars"}' {} + 2>/dev/null | head -40
          $GREP -rnE '[[:blank:]]{100,}(global\[|eval\(|new Function|require\(|Buffer\.from|fromCharCode|atob\()' "$dir" --include='*.js' --include='*.cjs' --include='*.mjs' --include='*.ts' --include='*.json' 2>/dev/null | $GREP -v node_modules | head -40
          echo "=== [6] eval / new Function / asset-require / CCCS & DPRK EtherHiding markers ==="
          $GREP -rnE "new Function|global\[['\"](!|_V)['\"]\]|require\(['\"][^'\"]+\.(svg|png|jpe?g|ico|woff2?)['\"]\)|child_process|process\.env\.jsbot|recursiveHttpUpload|\bss_inz\b|\bss_eval\b|verify-human/5-74|BCGZ1\||AppleAccountSync|@vscode/deviceid" "$dir" --include='*.js' --include='*.cjs' --include='*.mjs' --include='*.ts' --include='*.json' --include='*.py' 2>/dev/null | $GREP -v node_modules | head -40
          echo "================================================================"
          echo "WARNING: Passing preflight does NOT guarantee safety; open interview/untrusted code ONLY inside a disposable VM."
        '';
      };
    };
  };

  home.sessionPath = [
    "$HOME/.cargo/bin"
    "$HOME/.local/bin"
  ];

  home.sessionVariables = {
    EDITOR = "nvim";
    VISUAL = "nvim";
    PAGER = "less";
    LESS = "--RAW-CONTROL-CHARS --mouse --wheel-lines=5 --LONG-PROMPT";
    LESSOPEN = "";
  };
}
