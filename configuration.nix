{ pkgs, user, ... }:

{
  # Determinate's daemon owns /etc/nix/nix.conf and the nix daemon; nix-darwin
  # must not manage nix, or activation aborts. This makes all nix.* options inert.
  nix.enable = false;

  nixpkgs.hostPlatform = "aarch64-darwin";

  system.primaryUser = user;
  users.users.${user} = {
    home = "/Users/${user}";
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOXSH5vB+gqUXudqnSbdgsQpuGcyekNGsmj7kxTj/TPu personal-key"
    ];
  };
  system.stateVersion = 6;

  # The comprehensive-Mac layer. Grows over time; add settings incrementally.
  system.defaults = {
    NSGlobalDomain = {
      AppleInterfaceStyle = "Dark";
      KeyRepeat = 2;             # fast key repeat
      InitialKeyRepeat = 15;     # short delay before repeat kicks in
      AppleShowAllExtensions = true;

      # Kill macOS's automatic text meddling (autocorrect, smart quotes, etc.).
      NSAutomaticCapitalizationEnabled = false;
      NSAutomaticSpellingCorrectionEnabled = false;
      NSAutomaticInlinePredictionEnabled = false;
      NSAutomaticPeriodSubstitutionEnabled = false;
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
    };
    dock.autohide = true;
    dock.show-recents = false;   # keep the curated dock from filling up with recents
    # This list IS the pinned dock — declaring it drops Safari/Mail/etc.
    dock.persistent-apps = [
      "/Applications/Google Chrome.app"
      "/Applications/Obsidian.app"
      "/Applications/WezTerm.app"
      "/System/Applications/System Settings.app"
    ];
    dock.persistent-others = [ ];  # no folders/stacks on the right side
    menuExtraClock.ShowSeconds = true;     # menu bar clock with seconds
    controlcenter.BatteryShowPercentage = true;
    controlcenter.Sound = true;            # always show Sound in menu bar
    finder.AppleShowAllFiles = true;       # show hidden files; relaunch Finder to see it
    finder.FXPreferredViewStyle = "Nlsv";  # list view
    finder.CreateDesktop = false;          # no icons on the desktop
    WindowManager.StandardHideWidgets = true;  # no widgets on the desktop either
    trackpad.Clicking = true;              # tap to click

    # "Show Input menu in menu bar" off — no dedicated nix-darwin option for it.
    CustomUserPreferences."com.apple.TextInputMenu".visible = false;
  };

  # Never sleep on idle (applies to both battery and AC — systemsetup has no
  # per-source setting) so long-running agents stay active. The display still
  # sleeps on its own schedule, and closing the lid still sleeps the machine.
  power.sleep.computer = "never";

  # Key remaps, all owned by this one agent. Every keyboard: Caps Lock → Esc.
  # The external MX Keys (Bolt receiver 0x46d/0xc548) also swaps ⌘ and ⌥, so
  # its physical Alt/Start cluster matches an Apple keyboard's ⌥/⌘ order.
  # Not nix-darwin's system.keyboard.*: its global `hidutil --set` replaces
  # every device's mapping, wiping the MX swap on each switch and boot. Here the
  # global set runs first, then the MX override, which must repeat Caps → Esc
  # since a device mapping replaces the global one rather than merging.
  # 0x700000039 = Caps Lock, 0x700000029 = Esc, 0x7000000E3 = left ⌘, 0x7000000E2 = left ⌥.
  # Device-scoped mappings die with the device instance, so unplugging the dock
  # and replugging silently reverts the swap; LaunchEvents re-fires the agent on
  # every receiver attach. launchd keeps relaunching such a job until it takes
  # the event off the stream, which a shell script can't (an `sh -c` version
  # ran every 10s forever), so a tiny helper takes it, waits 2s for the HID
  # services to register, then execs the hidutil calls.
  launchd.user.agents.keymap.serviceConfig = let
    capsToEsc = ''{"HIDKeyboardModifierMappingSrc":0x700000039,"HIDKeyboardModifierMappingDst":0x700000029}'';
    swapCmdOpt = ''{"HIDKeyboardModifierMappingSrc":0x7000000E3,"HIDKeyboardModifierMappingDst":0x7000000E2},{"HIDKeyboardModifierMappingSrc":0x7000000E2,"HIDKeyboardModifierMappingDst":0x7000000E3}'';
  in {
    ProgramArguments = [
      "${pkgs.runCommandCC "iokit-event-then" { } ''
        mkdir -p $out/bin
        $CC -Wall -O2 -o $out/bin/iokit-event-then -x c - <<'EOF'
        #include <dispatch/dispatch.h>
        #include <unistd.h>
        #include <xpc/xpc.h>
        int main(int argc, char **argv) {
          if (argc < 2) return 64;
          xpc_set_event_stream_handler("com.apple.iokit.matching",
              dispatch_get_main_queue(), ^(xpc_object_t e) { (void)e; });
          dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
              dispatch_get_main_queue(), ^{ execv(argv[1], argv + 1); _exit(127); });
          dispatch_main();
        }
        EOF
      ''}/bin/iokit-event-then"
      "/bin/sh" "-c" ''
        /usr/bin/hidutil property --set '{"UserKeyMapping":[${capsToEsc}]}' &&
        exec /usr/bin/hidutil property --matching '{"VendorID":0x46D,"ProductID":0xC548}' \
          --set '{"UserKeyMapping":[${capsToEsc},${swapCmdOpt}]}'
      ''
    ];
    RunAtLoad = true;
    LaunchEvents."com.apple.iokit.matching".mx-keys-receiver-attached = {
      IOProviderClass = "IOUSBHostDevice";
      idVendor = 1133;    # 0x46D
      idProduct = 50504;  # 0xC548
      IOMatchLaunchStream = true;
    };
  };

  # nix-homebrew installs and owns Homebrew itself — nothing installs brew
  # imperatively. autoMigrate lets it adopt this machine's pre-existing
  # imperative install; it's a no-op on a fresh machine (nothing to migrate).
  nix-homebrew = {
    enable = true;
    inherit user;
    autoMigrate = true;
  };

  # nix-darwin declares packages; nix-homebrew provides the brew they run against.
  # cleanup = "zap" removes anything not declared here on every switch, keeping
  # this file the single source of truth for what's installed.
  homebrew = {
    enable = true;
    onActivation.cleanup = "zap";
    onActivation.autoUpdate = true;
    onActivation.upgrade = true;  # every switch also upgrades; no separate brew chore
    # herdr: not in nixpkgs 26.05; formula tracks upstream better anyway.
    # libyaml: ruby-build (via mise) locates it with `brew --prefix` when compiling ruby.
    # ffmpeg, nasm, ninja, pkgconf: fframes video renders; its ffmpeg-sys crate
    # links brew's ffmpeg (and its x264/x265/opus deps) through pkg-config.
    brews = [ "herdr" "act" "libyaml" "ffmpeg" "nasm" "ninja" "pkgconf" ];
    casks = [
      "codex"                  # OpenAI's terminal coding agent
      "vercel"                 # Vercel CLI (`vercel`/`vc`); native binary, not in nixpkgs
      "ngrok"                  # public HTTPS tunnels to local servers (webhook testing)
      "orbstack"               # fast Docker / Linux VMs on macOS
      "zed"                    # editor
      "claude"                 # Claude desktop app
      "chatgpt"                # ChatGPT desktop app
      "obs"                    # screen / video recording
      "discord"
      "slack"
      "zoom"
      "loom"
      "google-chrome"
      "wezterm"
      "raycast"
      "obsidian"
      "spotify"
      "wispr-flow"           # voice dictation
      "1password"              # desktop app
      "1password-cli"          # `op` — secrets never live in this repo
      "tailscale-app"          # GUI menu-bar app (bundles tailscaled)
      "ilok-license-manager"   # the Neural DSP plugin itself is a manual, licensed download
    ];
  };

  # Installed system-wide (the macOS-correct path); wezterm renders in it.
  fonts.packages = [ pkgs.nerd-fonts.hack ];
}
