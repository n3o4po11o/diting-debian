# Known issues and risks

State as of 2026-10-21 (kernel 7.2.10-diting r46, device-xiaomi-diting 0.7.17,
firmware-xiaomi-diting 0.9.5, phosh 0.54.0-1diting1, diting-firmware-setup
0.1.1). Device evidence is
in `docs/BRINGUP_STATUS.md`. Everything from "Open, device-confirmed" on is
from the Ubuntu 26.04 images with Phosh.

## Debian 13 with KDE Plasma: what is open on the `debian13` branch (2026-11-28)

The branch builds Debian 13 "trixie" with KDE Plasma where `main` builds
Ubuntu 26.04 with Phosh. The kernel, the device package and the firmware are
`main`'s; the distribution, the desktop and the packages rebuilt for them are
new. On 2026-11-28, in the evening, the owner image of it ran on the owner's
phone for the first time and came up to the login screen: the first entry is
what that showed. The rest is from building the tree and from reading the
packages' sources, not from the device; the order to try them in is the order
below. The image of 17:33 UTC went on the phone the same evening; what it
showed is in the entries too, each with when: 2026-11-28 from 17:53 UTC on
(the small hours of 2026-11-29 in China). The owner image built at 09:30
UTC on 2026-11-29 (device package 0.7.45, with everything of that day in it;
`make verify`: 111 checks, the known one about the kernel tree failing) has
not been on the phone: the entries of that day say what was tried on the
phone by hand. The kernel messages of that boot,
one by one, are in the last entry of this section.

- **The first image on the phone (2026-11-28, the owner image built at
  12:56 UTC).** It boots to sddm. The USB network works as designed: the
  phone is 172.16.42.1 and gives no address out, the computer takes
  172.16.42.2 (`docs/SAFE_TESTING.md`). What was wrong is fixed on the
  branch, and none of it is on that phone yet:
  - **The firmware was not extracted: the first boot went straight on.**
    `diting-firmware-setup` stopped at `fsck.erofs: unrecognized option
    '--path=/firmware'`: erofs-utils 1.8.6 of Debian 13 has no `--path`
    (Ubuntu 26.04's has it, and the script was written on that), and the
    `failed` marker it left kept the unit from trying again. So no DSP, no
    modem, no video codec, no Bluetooth firmware (`ipa 3f40000.ipa: error -2
    requesting "…/ipa_fws.mbn"`, `qcom-iris: firmware download failed`,
    `hci0: Direct firmware load for qca/diting/hpbtfw21.tlv failed`), no GPU
    firmware, and `diting-speaker-protection` failed after a minute with
    "no sound card". Fixed in diting-firmware-setup 0.1.5: where
    `fsck.erofs --path` is not there the vendor image is mounted read-only
    by the kernel's erofs, and extracted whole where the kernel cannot
    mount it; and the unit tries again when the package is another version
    than the one whose attempt failed (the marker names it). Verified on the
    phone with the script's `--build-only`, which reads the partitions
    read-only and builds the package into a directory without installing:
    `firmware-xiaomi-diting_0.9.6_all.deb`, 902 files, with the three
    firmware files above in it. And then seen at a boot: the owner image
    rebuilt with it (16:05 UTC) was flashed the same evening, and its first
    boot read the partitions, built and installed the package in 82 seconds
    and rebooted, as designed; the boots after it have the firmware (no
    "Direct firmware load … failed" in the kernel log but `regulatory.db`).
    One flaw of that first boot, fixed since: the service showed as failed
    with 'signal', killed by the reboot it had asked for itself
    (`systemctl reboot` without `--no-block` now).
  - **One ext4 error at the first mount: `EXT4-fs error (device sda37):
    ext4_validate_block_bitmap:423: comm ext4lazyinit: bg 79: bad block
    bitmap checksum`.** On the partition, exactly one block is not what the
    image says: the block bitmap of block group 79, the last of the 10 GB
    image, was all 0xff (every block taken) while its checksum and its free
    count said all free. The kernel set that group aside (128 MB not used
    for that boot) and went on; `dpkg --verify` found every package file
    intact; the blocks at the 2 GiB and 4 GiB boundaries are the image's.
    The kernel's resize was ruled out three times (the same image on a loop
    device, mounted, grown with the ioctl `systemd-growfs` uses: on the
    build host's 6.12, and on the phone's own 7.2.10, once in the first
    boot's order, read-only mount, remount, resize 0.6 s later, with cold
    caches), so it is the flashing that left that one block, most likely
    (`fastboot flash userdata rootfs.img`: the block is the 15th of a 64 MiB
    run the sparse image fills with zeros). The next image (with the check
    before the first mount) was flashed the same evening and showed no ext4
    error in three boots. It repairs itself: the error put
    the filesystem in the state "clean with errors", and the `fsck.ext4 -a`
    of the next boot checks it then. And since device package 0.7.40
    the initramfs checks a filesystem before its first mount, when
    the superblock says it was never mounted (`scripts/local-premount/
    diting-first-mount`: `e2fsck -f -p`). If it comes back with every
    flashing, it is the flashing to look at.
  - **The keyboard of the login screen was there, and could not be found.**
    breeze keeps it as a ToolButton in the footer that asks for an icon
    (`input-keyboard-virtual-on/off`) the breeze icon theme does not have,
    so it is a line of small text in the corner under the big buttons. Qt's
    virtual keyboard itself works: a tap on that line shows it. The image
    has `breeze-diting` since: the breeze of the image with the keyboard
    among the big buttons of the login page, with an icon the theme has
    (`packages/device-xiaomi-diting/sddm/breeze-diting.patch`, applied to
    the installed theme by `build-rootfs.sh`; the build stops if it does not
    apply). Seen in `ci/preview-login-screen.sh`, the greeter in its test
    mode on a virtual display: the button first of the row, the keyboard up
    after a tap. And the page has to be tapped once: it starts as the clock
    and shows the password field after that.
  - **`diting-audiopd.service` fails on every boot of that image** (the
    ADSP audio PD for the voice call modules): `adsprpcd audiopd` exits at
    10 s with "remote_init failed for domain 0, Device or resource busy"
    (`adsp_default_listener` cannot be opened, 0x72) while
    `diting-rootpd.service`, ordered before it, is attaching to the same
    DSP at the same moment. It did not run before that image, which had no
    ADSP firmware. **Looked into on 2026-11-28: not the order of the
    boot.** A restart by hand 13 minutes after it fails the same way, and
    each attempt makes the kernel's fastrpc driver log "No session
    available" three times. The ADSP's FastRPC node has three compute-cbs
    (`compute-cb@3` to `@5`), which is three sessions; `diting-rootpd`
    holds two of them (two descriptors on `/dev/fastrpc-adsp`), the audio
    PD daemon gets the third for `createstaticpd:audiopd` and none for its
    next open. On the Ubuntu images the same two units brought the sound up
    at a cold boot (`docs/AUDIO-SPF.md`); what differs here is not known.
    Not tried, because it stops a daemon on the owner's running phone:
    stop `diting-rootpd` and start `diting-audiopd` after it, to see how
    many sessions each needs. The candidates are more compute-cbs for the
    ADSP in the device tree, or the root PD daemon only once the audio PD
    is up. Sound through PipeWire does not wait for it: its sink and source
    were there with the unit failed. What calls sound like without it is as
    before.
  - **Wi-Fi does not work: `wpasupplicant` is not in the image.** The driver
    and its firmware are fine (ath11k, WCN6855 hw2.1, WLAN.HSP.2.0.c2;
    `wlp1s0` is there, the radio on, nothing blocked) and NetworkManager
    gives up: "device (wlp1s0): Couldn't initialize supplicant interface:
    Failed to D-Bus activate wpa_supplicant service", five times, then
    "supplicant interface keeps failing, giving up". Debian's network-manager
    only recommends wpasupplicant and `config/packages.list` does not name
    it (Ubuntu's desktop brings it). Fixed since: `wpasupplicant` is in
    `config/packages.list`, verify.sh looks for it in the image, and the
    owner image of 17:33 UTC has 2:2.10-24. Seen on the phone, on that image:
    the owner joined a 5 GHz network from the Plasma session (`fc_5G`,
    channel 161, signal 72; uptime 466 s), DHCP and DNS work, and the clock
    synchronized over it. The same list names no `wireless-regdb` (as on
    the Ubuntu images): `cfg80211: failed to load regulatory.db` is in the
    kernel log, and a scan from the shell listed one access point, the
    owner's own.
  - **No cellular data on a fresh image: there is no connection profile.**
    The modem is up and registered (LTE, CHN-CT, signal 84) and
    `rmnet_ipa0` is down: NetworkManager has `diting-usb0` and nothing else.
    The network mode and the data connection are each phone's own, set with
    Cellular Settings (which has not been opened on Plasma yet). **The data
    connection works on Debian 13.** ModemManager is in the image and
    running (`1.24.0-1+deb13u1diting3`, the build of the third row in
    `packages/modemmanager/README.md`, md5 `0aec1963…`); what dials is only
    what has a profile. By hand on the phone (2026-11-28, uptime 859 s):
    `nmcli con add type gsm ifname '*' con-name cellular apn ctnet
    connection.autoconnect-retries 1`, and NetworkManager dialed it by
    itself the moment it was added (autoconnect). Connected in under a
    second: `qmapmux0.0` on `rmnet_ipa0`, IPv4 10.21.227.129/30 and an IPv6
    address of China Telecom, default route metric 700 under Wi-Fi's 600;
    a ping bound to the interface 21 to 77 ms, 16 MB in 2.7 s; `ping6`
    over it works, a name has no AAAA answer on this network. Six minutes
    watched after that without a loss of registration, the redial watchdog
    quiet (it probes `qmapmux0.0`, the link here too), ModemManager not
    restarted. The profile stays on that phone, autoconnect on. Harmless
    and not looked into: NetworkManager warns twice per connection that it
    cannot set the link's MTU to 1500 (`Invalid argument`; the link stays
    at 1496) and goes on; and a `nmcli con up` of a profile that is being
    auto-activated cancels that activation ("deactivating, reason
    'new-activation'") and is logged as a failed one.
    **Also not in a fresh image: `/etc/diting/modem-mode`.** The modem came
    up with "2g, 3g, 4g, 5g; preferred 2g" and `csps-1` (as on the Ubuntu
    images after a reinstall), dropped its registration once at uptime
    191 s (`cs-domain-not-available`, 14 s) and then held it for the 50
    minutes watched. The owner's setting is in `docs/CN-ADAPTATION.md`;
    on Plasma it is Cellular Settings that writes the file, and it has not
    been opened there.
  - The account of the images is `debian` since 2026-11-29 (the owner's
    decision); `ubuntu` until then. A tree that goes on from an earlier build
    has the account renamed, its home moved along.
  - `smartmontools.service` failed on every boot: `plasma-disks` depends on
    it, and the phone's storage has no SMART. `plasma-disks-` is in the
    desktop list now.
  - **The APN is the modem's, and a connection needs none.** The modem
    keeps the APN in its own storage, as the profile the initial EPS
    bearer uses; ModemManager exposes it on this image as on the Ubuntu
    ones (`InitialEpsBearerSettings` of the Modem3gpp interface:
    profile-id 1, apn `ctnet`, with China Telecom's user name and
    password; `mmcli -b 0`; `qmicli --wds-get-profile-list=3gpp` lists
    `ctnet`, `IMS`, `ctwap`, `sos`). It is there whatever rootfs runs,
    after a rootfs installed again too. Nothing reads it to make a
    connection: no image of this port shipped a GSM profile (the owner's
    question, 2026-11-29, was why the Phosh images seemed to); Cellular
    Settings' new connection starts with an empty APN on the Ubuntu images
    as here (the install guide of those named three ways to set it:
    Settings → Mobile Network of GNOME Settings, which `phosh-full`
    brings, the app, or nmcli; whether that page showed the modem's APN
    was not looked up in its source). But a connection that names no APN
    dials, with what the modem carries: by hand on the phone
    (2026-11-28), `nmcli con add type gsm ifname '*' con-name
    cellular-noapn connection.autoconnect no connection.autoconnect-retries
    1` and `nmcli con up cellular-noapn`: activated in 2 s, IPv4
    10.2.117.98/30 and an IPv6 address, ping 28 ms, with the APN-typed
    connection back afterwards. So an image can ship a profile with no
    APN, and nothing of the owner's carrier is in it: each modem dials
    with the APN it carries, and one whose modem carries none gets it
    typed in Cellular Settings. Tried once, one phone and SIM (China
    Telecom); not across a boot or a suspend; Cellular Settings would list
    that profile with an empty "APN" in its row.
  - **A user's `ping` said "socket: Operation not permitted … missing
    cap_net_raw+p capability or setuid?"** (on the phone, 2026-11-28). Not
    a capability lost on the way: Debian's `iputils-ping` (3:20240905-3) is
    neither setuid nor `cap_net_raw` and has no postinst, and the image
    keeps file capabilities (the ones of `kwin_wayland`, powerdevil and two
    helpers are in it, and `mkfs.ext4 -d` carries xattrs). Since
    20240905-2 `ping` uses the unprivileged ICMP sockets, which
    `net.ipv4.ping_group_range` opens, and that was the kernel's `1 0`:
    the file that sets it is `/usr/lib/sysctl.d/50-default.conf` of
    `linux-sysctl-defaults`, which `procps` only recommends and the build
    installs no recommends. Set by hand on the phone
    (`sysctl -w net.ipv4.ping_group_range="0 2147483647"`), `ping` and
    `ping6` of the user work at once; that does not survive a reboot.
    Fixed since: `linux-sysctl-defaults` is in `config/packages.list` and
    verify.sh looks for it; in the owner image of 19:28 UTC, not
    flashed. **Tested on the phone** (2026-11-28, after the session was
    logged in): with the range put back to the kernel's `1 0` the user's
    `ping` says "socket: Operation not permitted"; the package installed
    from the archive (4.12.1, the version the image build takes) and
    `systemctl restart systemd-sysctl` (the step of the boot) give `0
    2147483647`, and `ping` and `ping6` of the user work. The package stays
    on that phone. What else the file sets, read on the phone after it:
    `kernel.sysrq` 438 (0x1b6; the kernel is configured with 1),
    `kernel.core_uses_pid` 1, `rp_filter` 2 on the interfaces and as the
    default (`all` stays 0), `promote_secondaries` 1 as the default,
    `fs.protected_*` 1/1/2/1, `vm.max_map_count` 1048576;
    `net.core.default_qdisc` stayed `pfifo_fast`.
  - **`diting-voice-call.service` died at every start, every 2 s** (on the
    phone, 2026-11-28). It was not in `systemctl --failed`: it was never
    anything but "activating (auto-restart)". 1042 restarts and 14,615
    journal lines in 38 minutes, and no audio path for a call. The script
    takes `GLibUnix.signal_add` when that module can be imported; on
    Debian's PyGObject 3.50 the module is there and has only
    `signal_add_full`, so the start was an `AttributeError`, which it did
    not catch (3.52, Ubuntu 26.04, has the function). The fixed script, run
    by hand on the phone as root: starts, "waiting for calls", exits 0 on
    SIGTERM (the handler is what `signal_add` is for), and touches no
    mixer while there is no call. Fixed in device package 0.7.41: the
    import asks for the module's version first, and falls through on
    `AttributeError` as on `ImportError`, to `GLib.unix_signal_add`; the
    unit gets a start limit (ten starts in two minutes), so that a daemon
    that dies at each start ends as failed, where it can be seen. **Installed
    on the phone** (device package 0.7.41 at 18:48 UTC, `dpkg -i`): the
    service came up at the next start ("waiting for calls") and was still
    running, the same process, an hour later; 0.7.42 has the same fix. In
    the owner image of 19:28 UTC, not flashed, and no call was made:
    whether a call has audio is not known (the audio PD daemon is the
    `diting-audiopd` entry, and the modem's network mode is the cellular
    one).
  - **The device package did too much and too little at an upgrade** (seen
    on the phone, 2026-11-28, installing 0.7.41 over 0.7.40: two files
    differed). Its postinst regenerated the initramfs at every install, and
    debhelper's `update-initramfs` trigger made that once more, so the
    initramfs and the two boot image files under `/boot/diting` were
    rewritten each time; and no service was restarted at all
    (`dh_installsystemd --no-start --no-stop-on-upgrade`, so that the USB
    gadget is never stopped), so a changed daemon kept its old code until
    a reboot. Since 0.7.42 (the owner's rule: an upgrade acts only on what
    it changed):
    - `preinst` records the content of every file of the installed
      version; `postinst` tells what differs now, and acts on that only
      (the documentation does not count: the changelog differs between any
      two versions).
    - The initramfs is asked for (`dpkg-trigger --no-await
      update-initramfs`; `dh_installinitramfs --noscripts` in
      `debian/rules`, so that debhelper adds no trigger of its own) when
      a hook, a script or a program the hook copies in changed, or at a
      first installation. Run by hand, where there is no dpkg run to
      activate a trigger for, it runs `update-initramfs` itself.
    - systemd re-reads its files when one of the package's changed; udev
      reloads its rules when a rule changed.
    - Of the package's services only a daemon (not `Type=oneshot`) that
      runs, or failed, is restarted, and only when its unit file or a
      program it runs changed: its Exec lines, and three levels of what
      those call. Oneshot units set state for a boot and take effect at
      the next one; so does a daemon that was not running. Never
      restarted: `diting-usb-gadget.service` (the link an upgrade runs
      over) and `diting-audiopd.service` (once per ADSP boot).
    - Without a record and another version before (an upgrade interrupted
      by a reboot) everything counts as changed; with the same version
      (`dpkg-reconfigure`) nothing does.
    On the phone with 0.7.42: installed over itself, "changed: nothing",
    no boot file touched, no service restarted; by hand with the record of
    `diting-voice-call` altered, "changed: /usr/libexec/diting/
    diting-voice-call", "restarted: diting-voice-call.service", and that
    process alone; with that of `diting-usb-gadget` altered, the initramfs
    regenerated and `diting-hardware-recovery.service` restarted, the
    gadget untouched. Two things that are not the package's to change:
    dpkg itself unpacks every file of the package at every install (new
    inodes, the same content for the ones that did not change), and an
    upgrade from a version before 0.7.42 regenerates the initramfs one
    last time, by the trigger of the old version. `ci/tests.sh` section 28
    plays these upgrades on a made-up root.

- **The desktop on a phone: started once, by the owner, not looked at by
  an agent.** KDE Plasma 6.3.6 (Debian's `kde-plasma-desktop` with its
  recommends), started by sddm with the Plasma (Wayland) session. On
  2026-11-28 the owner logged in at about uptime 350 s (the owner image of
  17:33 UTC; the phone's clock said 17:40 then, see "The clock" below),
  and 35 minutes later the session was running: `kwin_wayland`,
  `plasmashell`, `maliit-keyboard` (the input method `kwinrc` names),
  PipeWire 1.4.2 with its sink and source, Chatty. What kwin wrote to
  `~/.config/kwinoutputconfig.json`: DSI-1 at 1220×2712, 60 Hz, scale 1.5,
  no rotation, auto-rotation "InTabletMode". `plasma-discover`, which
  plasmashell starts at login, crashed with SIGSEGV at uptime 457 s, once;
  its stack has no symbols and it was not looked into. Not seen: touch,
  rotation, the keyboard on demand, what the power key does (powerdevil's;
  logind's own handling stays off, so a press does nothing while no session
  runs), blanking, and suspend after idle, which powerdevil turns on by
  default (ten minutes; `docs/ALWAYS-ONLINE.md` has the switch).
- **Logging in without a keyboard.** sddm's greeter is told to load Qt's
  virtual keyboard and to use KDE's breeze theme, one of the two installed
  that have the button which shows it (`/etc/sddm.conf.d/10-diting.conf`).
  The greeter itself runs on Xorg, Debian's default; Plasma (X11) is offered
  next to Plasma (Wayland), which is the one selected first (the only session
  in the Wayland directory). In the session and at the lock screen Maliit is
  kwin's input method (`/etc/skel/.config/kwinrc`, so in the account the
  image creates; Debian names its desktop file
  `com.github.maliit.keyboard.desktop`). On the phone (2026-11-28) the
  greeter's keyboard came up (first entry); the theme named now is
  `breeze-diting`. Maliit in the session and at the lock screen has not been
  seen: no session was started yet. If the greeter's keyboard does not come
  up, the public image cannot be logged in to (its account has only the PIN,
  and sshd takes keys only); the owner image can, over SSH, and its account
  needs `sudo passwd debian` before the login screen lets it in.
- **Chinese from a physical keyboard, and no virtual keyboard while one is
  attached** (2026-11-29, the owner; device package 0.7.43; in the owner
  image built at 09:30 UTC that day, which has not been on the phone). KWin
  runs one input method at a time (`[Wayland] InputMethod` of
  kwinrc) and restarts it when the entry changes. Under Maliit a physical
  keyboard gets no input method at all, so it types Latin only; with a
  keyboard and a mouse attached the on-screen keyboard still came up for
  the owner. fcitx5 turns the physical keys into Chinese but has no
  on-screen keyboard. So the input method follows the keyboards attached:
  **`diting-input-method`**, a user unit of the device package
  (`/usr/lib/systemd/user`, enabled by `10-diting-user.preset` for every
  user, started with the graphical session), watches udev, and writes fcitx5
  into kwinrc while any device that udev marks `ID_INPUT_KEYBOARD` is
  attached (USB, Bluetooth, a virtual one; none of the phone's own input
  devices carries that mark) and Maliit when the last one is gone. It
  writes only when the choice differs from what is there. A mouse alone
  leaves Maliit in place, since there would be no other way to type; KWin
  then shows it for a touch and not for a click
  (`InputMethod::shouldShowOnActive`). `fcitx5-pinyin` is in the desktop
  package list, and the package's `/etc/xdg/fcitx5/profile` is the default
  group of fcitx5: the English layout, then pinyin, which Ctrl+Space (or
  Shift) switches to and back. A field starts in English. On the phone, the
  same day: typed with keys from a virtual keyboard device (ydotoold), so
  through evdev, KWin, the input method and the app, into Chromium:
  `nihao ` gave `你好` and `zhongguo ` gave `中国` with pinyin active, and
  with English active the same keys gave `nihao ` and `abc `; Ctrl+Space
  switched each time (five times over three runs), Shift once. With the
  keyboard attached the service chose fcitx5 within about two seconds of
  the udev event and Maliit as fast after the device was gone (two rounds,
  real udev events, watched on a scratch config so as not to touch the
  owner's session); the package installed over 0.7.42 reported
  the four new files as changed and nothing else, deb-systemd-helper made
  `/etc/systemd/user/graphical-session.target.wants/diting-input-method.service`
  as written in verify.sh, and installing it again reported "changed:
  nothing". `ci/tests.sh` section 30 plays the choices on stand-ins. Not
  done: the owner has not typed with the real B.O.W keyboard under it (the
  phone is ready for that); in one of the runs with two keyboards attached
  Ctrl+Space did not switch, while the next runs under the same conditions
  did each time: the test window had taken the focus from what the owner
  was doing, so the likely cause is their input, and it was not explained.
  **The Maliit keyboard without a keyboard attached** (the owner, the same
  day: "how do I switch Maliit to Chinese?"). It ships simplified Chinese
  typed as pinyin (`zh-hans`; `zh-hant` too) under
  `/usr/lib/aarch64-linux-gnu/maliit/keyboard2/languages/`, but Debian's
  default enables English only (`org.maliit.keyboard.maliit
  enabled-languages` is `['en']`), and with one layout the key beside
  `?123` is the emoji picker, so there was nothing to switch to. With two
  layouts that key is the language switcher: a tap goes to the next layout,
  keeping it pressed opens the menu (the layouts, emoji, and a "Settings…"
  item that calls for Ubuntu Touch's system settings and does nothing
  here; `LanguageKey.qml`, `LanguageMenu.qml`). On the phone
  `gsettings set … enabled-languages "['en', 'zh-hans']"` was run in the
  owner's session (the owner's own value now; whether the running keyboard
  showed the globe at once was not seen, it is the owner's to say). For
  every new account the package ships the default since 0.7.44:
  `/usr/share/glib-2.0/schemas/10-diting-maliit.gschema.override`. Checked
  on the phone: installed by hand and compiled, a new user's default came
  out `['en', 'zh-hans']` and so did the owner's value after a reset; the
  package installed over 0.7.43 reported that one file as changed, dpkg's
  trigger of libglib2.0 recompiled the cache at once, and installing it
  again reported "changed: nothing" (that trigger does run again on every
  install, since dpkg rewrites the file: about a second, harmless). Not
  seen: anyone typing Chinese by touch. To have something else enabled:
  `gsettings set org.maliit.keyboard.maliit enabled-languages "['en',
  'zh-hant']"`, or hold the language key and pick; the active layout is
  `active-language`.
  **The "Settings…" item of that menu** (the owner: it showed "error – KIO
  client: could not read file settings://system/language"). The item calls
  `Keyboard.showSystemSettings()`, which opens
  `settings://system/language`, the address of Ubuntu Touch's system
  settings; nothing answers the scheme here, so KIO tried to read the
  address as a file. Since device package 0.7.45 a desktop file,
  `/usr/share/applications/diting-maliit-settings.desktop`, claims the
  scheme (`MimeType=x-scheme-handler/settings;`) for
  `/usr/lib/diting/diting-maliit-settings`: a `kdialog` checklist of the
  layouts the keyboard ships (42; the codes, with a name for the Chinese
  ones) with the enabled ones ticked, writing `enabled-languages`, and
  `active-language` when the layout in use is not among the chosen ones.
  KIO looks for such a handler before it reads an address
  (`DesktopExecParser::hasSchemeHandler`), and the entry is also in the
  launcher as "Maliit Keyboard Layouts". Checked on the phone: with the
  session's environment `kde-open settings://system/language` started the
  script and its dialog; on stand-ins the script wrote what it should (the
  layouts kept, another one alone, the dialog cancelled); the package
  installed over 0.7.44 reported the two new files and, installed again,
  "changed: nothing". Not seen: the item in the menu itself on the screen
  (Maliit opens the address with the Qt 5 KIO inside its own process, the
  same lookup). Learned on the way: from an ssh shell KDE's tools do not
  find scheme handlers unless the session's environment is loaded first
  (`systemctl --user show-environment`: `XDG_CURRENT_DESKTOP`, …): three
  attempts failed that way before one with the environment worked.
  Things learned on the way:
    - `kwriteconfig6` announces nothing by default: KWin learns of the
      new entry only from a write with `--notify` (KConfigWatcher listens
      for `org.kde.kconfig.notify.ConfigChanged` on the session bus), or
      when KWin starts.
    - fcitx5 picks up a default profile from `/etc/xdg/fcitx5/profile` only
      while the user has none, and copies it to `~/.config/fcitx5/profile`.
    - `fcitx5-remote -r` once made fcitx5 drop pinyin from a profile
      written while it ran (it then saved the group without it); a profile
      in place before fcitx5 starts is taken every time. To apply one,
      restart the input method (switch the kwinrc entry back and forth).
    - `fcitx5-remote` run while no fcitx5 is there starts one over D-Bus
      that is not KWin's input method.
    - Meta is the Plasma launcher's key: a shortcut with it moves the
      focus away from the field.
    - After an upgrade of the package the user service starts with the next
      login (the package starts nothing); `systemctl --user start
      diting-input-method` starts it in a session that runs.
- **The screen on automatic wake-ups.** In suspend mode the phone wakes by
  itself every 480 s (the ADSP charger message). The Phosh of the Ubuntu
  images was patched to keep the screen off then, reading
  `/run/diting-resuspend.dark`; nothing reads it under Plasma yet, and
  `diting-resuspend` still puts the phone back 20 s after such a wake: if
  powerdevil lights the screen on resume, it is on for those 20 s.
  `session_inhibited()` there asks powerdevil's `HasInhibit` now (read from
  its source, `daemon/powerdevilfdoconnector.cpp`; not seen on the phone).
- **The GPU's SQE firmware is the vendor's.** Debian 13 has no package with
  `gmu_gen70000.bin` and `a730_sqe.fw`, so firmware 0.9.6 takes them from
  `/vendor/firmware` at first boot, with the rest. The GMU firmware is the
  same bytes as linux-firmware's on the owner's unit (sha256 `b2d3f0e2…`);
  `a730_sqe.fw` is another version than the one the Ubuntu images ran (74676
  against 75924 bytes; the driver has no version check for it). If the GPU
  misbehaves on Debian, this is the first thing to swap: linux-firmware's
  `a730_sqe.fw` into `/lib/firmware/updates/qcom/`. Vendor images that name
  the GMU firmware `a730_gmu.bin` are accepted too. If the firmware copy
  fails there is no GPU at all, and no desktop.
- **Vulkan: `vulkaninfo` said "Found no drivers!"** (the owner, 2026-11-29,
  16:05 UTC, on the phone with the image of 17:33 UTC and that day's packages added by
  hand). The loader (`libvulkan1`) and the tools (`vulkan-tools`) were
  installed and no driver was: `/usr/share/vulkan/icd.d/` did not exist
  and `/etc/vulkan/icd.d/` was empty. `config/packages-desktop.list` named
  `vulkan-tools` and not `mesa-vulkan-drivers`; Debian's vulkan-tools
  brings no driver, and recommends are not installed. The package from
  the archive is the whole cure (`apt-get install mesa-vulkan-drivers`,
  25.0.7-2+deb13u1, the Mesa the OpenGL driver comes from, unpatched):
  on the phone at once `vulkaninfo --summary` listed "Turnip Adreno (TM)
  730", Vulkan 1.4.305, beside llvmpipe, the software rasterizer of the
  same package; and a small program without a window, which clears an
  image and copies it back, found all 65536 pixels right in both of its
  checks, at 0.11 ms a frame (llvmpipe: 2.77 ms), with nothing in the
  kernel log. The Ubuntu line ran the same driver as 26.0.8
  (`docs/liuqin-study/FEATURE_MATRIX.md`). In the desktop list since,
  before `vulkan-tools`; verify.sh looks for the package and for the
  driver's ICD and library in the image; `ci/tests.sh` section 31. In the
  owner image built at 16:44 UTC that day, with nvtop 3.4.0 and the two
  tool packages (134 checks, 133 passed, the known one about the kernel
  tree failing); not flashed.
  **In the session, by the owner (2026-11-29, about 18:00 UTC): `vkcube`
  and `vkmark` (the archive's, 2025.01-1: a benchmark with a window, over
  the Wayland window system) both ran without a problem** - the one part a
  program without a window does not reach.
  **The test program, `diting-vulkan-test`** (`diting-vulkan-tools`, built
  by `make packages` with nvtop and the other tools; the owner asked for a
  program to test Vulkan). Eight checks without a window, each in a child
  of its own; DEBUGGING.md says what each does. On the Adreno 8 of 8 pass.
  Its bench is the load of diting-gpu-bench: 21.08 ms a frame on the GPU,
  46 frames/s, where the OpenGL ES program has 21 ms and 35-44 frames/s.
  On llvmpipe 7 of 8: its compute shader kills the process with an illegal
  instruction (LLVM 19.1.7's code for this CPU); reported as FAIL with the
  signal, and the graphics of llvmpipe are fine. The builder image has
  `libvulkan-dev` and `glslang-tools` since, for `ci/tests.sh` to compile
  the program against the real headers and its shaders with glslang, and
  to run it on a host that has no driver (section 32). In the owner image
  built at 18:11 UTC that day (141 checks, 140 passed, the known one
  about the kernel tree failing); not flashed.
  Looking at verify.sh over this found eight checks of the day before
  that were written wrong (they passed only because what they looked for
  was there), in three shapes:
  `t "..." a && b` runs its second half outside `t` (five; with `in_image`,
  under `set -e`, a missing first file ended the whole run there - which is
  what an image without the tools did);
  `sh -c "grep -q a && grep -q b" <<< line` gives two greps one input, and
  the first leaves the second nothing (two: on the new image both tool
  packages looked as if they lacked their dependencies); and `in_image` was
  defined below its first use. Now `in_images`, `has_lines`, `has_words`
  and `depends_of` are one command each, and `ci/tests.sh` section 31 runs
  them as verify.sh has them, has each defined before its first use, and
  refuses any check of verify.sh that chains a second command outside `t`
  or feeds two commands one input. verify.sh runs to its end on an image
  that lacks some of what it looks for (the one of 09:30 UTC: 120 passed,
  14 failed, among them the known one about the kernel tree).
  The first owner image built with the driver (16:37 UTC; built again
  at once, also because its build had been started without
  `ROOTFS_SSH_PUBKEYS`) had nvtop 3.2.0 of the archive and none of the
  tools, although they were built:
  build-rootfs.sh chose nvtop, libqcnpuperf and the two tool packages by
  counting files in `output/debs`, four or none, and the tools' first
  builds (0.1-1) were still there beside 0.1-2: six files. It takes the
  newest of each now, and `ci/tests.sh` runs that block against a
  directory with both builds.
- **Rebuilt for Debian, compiled, not run with the hardware:** ModemManager
  1.24.0 with the three patches (they applied to it unchanged);
  cellular-settings 0.1.1, with rustc and cargo 1.97 from backports and one row
    changed (New connection is an activatable ActionRow: AdwButtonRow needs
    libadwaita 1.9, Debian has 1.7); qcom-va-driver, ffmpeg, fastrpc, hexagonrpcd
    and the device package. Since on the phone (2026-11-28): ModemManager
    with the hardware, a whole dial (the cellular entry above); and
    `vainfo` opening the driver's `msm_drv_video.so` (VA-API 1.22, "Iris
    V4L2 stateful VA-API backend", the H.264 decode and encode profiles
    listed; nothing was decoded).
- **Compiled since, not run with the hardware:** libcamera 0.7.1
  (trixie-backports) with six patches (0006 renames `YamlObject` to `ValueNode`
  in the autofocus patch, which 0.7.1 needs), iio-sensor-proxy 3.9 with libssc
  on Debian's 3.7 packaging, and PipeWire's camera plugin built against that
  libcamera. `libcamera-doc` is not built. In the owner image of 2026-11-28.
  On the phone (2026-11-28): `cam -l` lists both back cameras, `s5k4h7`
  and `s5khm6`, with the simple pipeline handler and `uncalibrated.yaml`;
  nothing was captured.
- **Not built from zero to the end in one run of the driver.** The from-zero
  build on the x86_64 server (the arm64 steps emulated) was stopped by the
  owner in its rootfs stage on 2026-11-28, as too slow. Since then both rootfs
  were built from zero once each (32 and 31 minutes) and `make release`,
  `make verify` ran, by hand on the server
  (`docs/BUILD_PIPELINE_OPTIMIZATION.md`); `ci/build-fromzero.sh` itself has
  not run to its end.
- **Chromium is Debian's package.** The VA-API path of the snap (its own copy
  of `v4l2_drv_video.so`, `diting-chromium-vaapi`) went with the snap and
  with `libva-v4l2-stateful`; Debian's Chromium uses the host's driver,
  `msm_drv_video.so`, like every other program. Hardware decoding in it was
  measured on 2026-11-29 for VP9 at 4K only (the entry "YouTube in
  Chromium" below); the other formats were not tried. Firefox is the same
  package as before (Mozilla's); the pref that makes it try VA-API on this
  GPU is in `qcom-va-driver` now.
- **A 4K film: frames lost in mpv, Chromium and Firefox, and the sound
  ahead of the picture** (the owner, 2026-11-29, on the owner image of
  18:11 UTC: a VP9 file, 3840 x 2160 at 25 frames a second; "切换到
  opengl 是个解决办法但不是合理的解决办法", several programs, one
  fault). **Open; stopped by the owner that night, the state written
  down here.** What was found, in the order it matters:
  - The decoder is not it. Debian's ffmpeg through VA-API decodes 20 s of
    the film in 3.1 s with 1.2 s of CPU (software: 36.6 s of CPU). With
    `IRIS_VAAPI_DEBUG=1` the driver shows every frame: 371 decoded, each
    exported straight from the decoder's CAPTURE buffer, **no copy at
    all**. The driver's copy (a memcpy on the CPU in our build) is only
    for a surface exported *before* it is decoded: mpv's 128 x 128 probe
    surfaces, and a GPU producer's frame on its way to the encoder. (A
    first reading of the source took that copy for the cause of all this;
    the debug output on the phone showed it is not on the playback path,
    and qcom-va-driver 0diting8, built with the GPU copy, changed nothing
    in playback. Nothing of that reading is in the tree.)
  - Every player believes it is in sync. mpv (OpenGL, hardware or
    software decoding, PipeWire or ALSA direct): `avsync` +0.0002 s, no
    frame dropped or late. Chromium, through its DevTools protocol
    (`requestVideoFrameCallback`): in a window at 60 Hz 1000 frames
    presented, none dropped, each frame shown between 36 ms before and 16
    ms after its time; fullscreen at 120 Hz 1000 presented, none dropped,
    33 ms before to 0 ms after, frames 40 ms apart (p95 42 ms);
    fullscreen at 60 Hz 949 presented, none dropped, 34 before to 38 after,
    frames 48 and 32 ms apart as 25 frames on 60 Hz go, one hitch of 2 s.
    Chromium's own decode-to-present time: 130 ms median.
  - The owner, watching and listening: sound ahead in mpv and Chromium,
    with software decoding too, with the sound going straight to ALSA
    (`mpv --ao=alsa --audio-device=alsa/hw:0,0`, which bypasses PipeWire
    and the system volume), at 60 Hz; about 100 ms by an mpv
    `--audio-delay` sweep (40, 80, 120 ms: 80 to 120). So it is neither
    the hardware decode, nor the rendering path, nor PipeWire's latency,
    nor the refresh rate.
  - What is left, and how to tell them apart: the file, or the phone
    after the players - the compositor and the display making the picture
    100 ms late, or the sound leaving 100 ms earlier than the players
    are told. A test clip with a flash and a beep on the same instant
    every second was made for it (`/home/debian/synctest.mp4` on the
    phone; the command is in DEBUGGING.md) and played twice; the owner
    stopped before saying what they saw. **That answer is the next
    step**: the beep with the flash means the file, the file's own
    offset; the beep first means the phone. For the phone: the same
    `--audio-delay` sweep on the test clip gives the size, then a
    microphone recording of the beep against the flash time, and Wayland
    presentation feedback, split the audio path from the video path.
  - mpv's ways to the screen (the film, hardware decoding, the GPU's busy
    time from `diting-gpu-metrics`): Vulkan is mpv's default here - its
    `vo=gpu` takes the Vulkan context, Turnip through libplacebo - with
    the GPU 65 to 99% busy (76 to 99 at 120 Hz), frames late, tearing,
    and mpv not answering its control socket; on OpenGL 25.00 frames a
    second and none dropped, the GPU about 40 to 60% busy; on
    `--vo=dmabuf-wayland`, which hands the frames to the compositor, the
    GPU 0% busy and mpv cannot see what becomes of them (the owner: not
    smooth). Chromium draws with Mesa's OpenGL (its GPU process loads
    libEGL_mesa and libgallium). Firefox was not measured. **Open, apart
    from the sync: why Vulkan costs mpv so much here.**
  - Two lines the driver prints at the start of every run are not errors:
    `iris-vaapi: I420 surfaces cannot be exported (VA status 0x14)` (mpv
    tries each pixel format to see which the GPU can take, and says so:
    "may log bogus errors"; I420 is not implemented) and `iris-vaapi:
    unsupported profile (VA status 0xc)` (a profile asked of the driver
    that it does not have).
  - Two things tried and set aside: `/etc/mpv/mpv.conf` with
    `hwdec=auto-safe` and `gpu-api=opengl` (a device package 0.7.46 that
    is not in the tree; the owner does not take it for the fix), and
    qcom-va-driver 0diting8 (not in the tree either; its missing
    Build-Depends for the tests are worth keeping). The scripts and the
    phone's logs are in `output/av-20261129/` on the Mac.
- **YouTube in Chromium: video and audio out of sync** (the owner,
  2026-11-29: "YouTube, VP9 hardware decoding on, 4K", the video
  `https://www.youtube.com/watch?v=NwHIfymq6h0`). **Open; the owner asked
  to have it written down and looked into later.** It was not reproduced
  that day, and the owner's conditions are not known. Four questions wait
  for them:
    1. Full screen in landscape, or a window?
    2. Out of sync from the first second, or after playing a while?
    3. Does the picture stop and jump while the sound goes on, or is it
       smooth but late?
    4. Chromium, or Firefox?
  What was measured, all in Chromium 156 (Debian's package): a Chromium of
  the test's own with a profile of its own, driven over the DevTools
  protocol, the page read once a second for the frames decoded and
  presented and for how far the last frame presented is behind the media
  clock, which follows the audio.
    - That video at 2160p over VP9, in a window, portrait, screen on and
      unlocked: over 40 s 978 frames presented, none dropped, the last
      frame presented 12 to 43 ms behind the media clock. It was decoded in
      hardware: the player's panel named `VaapiVideoDecoder`, the host's
      `msm_drv_video.so` (`qcom-va-driver` `0diting7`).
    - The same video decoded in software, VP9 at 4K on the CPU: 74 frames
      a second, so the CPU is not the limit either.
    - A 4K VP9 file of the test (60 s, with sound), from a local server:
      about two seconds of a still picture at the start, then smooth.
    - A second run meant to be the software one saved no data (the test's
      fault); not done again.
    - With the screen locked nothing is presented at all (KWin stops
      drawing the window: 0 frames presented), so a measurement counts only
      with the screen unlocked.
  So in a window nothing was wrong; full screen in landscape, a frame rate
  near the 60 Hz of the screen, and playing long were not measured. First
  steps once the questions are answered: the same measurement under the
  owner's conditions (full screen in landscape; a quarter of an hour, to
  see whether the lag grows), and what the player drops then
  (`droppedVideoFrames`, the player's "Stats for nerds" panel).
- **RustDesk runs a real session on Plasma now, with three faults: the
  phone is sluggish while a session is up, a turn of the screen freezes the
  picture, and the very first connection needs the portal's dialog answered
  within seconds** (2026-11-30; the owner asked for the RustDesk of the
  Ubuntu line, parked below, to be dealt with on Debian 13, and decided
  that RustDesk is not to go into any image). The numbers, the places in
  RustDesk's and KWin's sources and the scripts are in
  `docs/VIDEO_ENCODE.md` 12.10. What is on the phone: the official
  `rustdesk-1.5.3-aarch64.deb`, installed, enabled at boot, no password,
  direct access off.
    - Verified on the phone, with RustDesk 1.4.6 on the Mac as the
      controller over the LAN: the picture; the encoder is the iris core
      over qcom-va-driver (`used preference: Auto, encoder: H264`,
      `h264_vaapi` at 2712×1220, the driver's trace one line per frame) and
      the decoder VideoToolbox; the mouse through uinput (635 batches of
      events in 20 s); the second connection takes the screen without a
      dialog, the portal answering in 0.7 s with the same `restore_token`;
      with the connection manager alive, the audio service runs. uinput
      needs nothing on this image: systemd creates `/dev/uinput` at boot
      from the kernel's `modules.devname`
      (`/run/tmpfiles.d/static-nodes.conf`), and the first open of it loads
      the module.
    - **The phone is very sluggish while a session is up** (the owner:
      operating the phone directly; smooth the moment the session dropped).
      Not CPU or GPU: 95% of the CPU idle, RustDesk's `--server` 10–16% of
      one core, the GPU at its lowest frequency, 220 MHz, the whole time;
      pinned at 862 MHz through the `userspace` governor, the capture rate
      did not move (25–60 frames a second while the screen changed), and
      the governor was put back to `simple_ondemand`. KWin's main thread
      showed 0–1% of CPU and sleeping in the per-second samples; one 1 s
      sample of 95% earlier was not seen again. My reading, not
      established: KWin has to read every captured frame back from the GPU
      for a client that takes system memory
      (`OutputScreenCastSource::render(QImage*)`), on the thread that
      paints, and that breaks the pacing. Not tried: fewer frames a second
      (the consumer negotiates the rate, and RustDesk fixes it), or a
      DMA-BUF path, which is what KDE's own KRdp takes.
    - **A turn of the screen freezes the picture.** The stream's width and
      height have to swap; KWin logs `kwin_screencast: "DSI-1" Stream
      error: Format negotiation failed` and RustDesk does not rebuild the
      stream: the picture on the Mac stops, the session and the sound go
      on. Do not turn the phone during a session; reconnect if it was
      turned.
    - **The first connection ever** has a dialog that must be answered
      fast. The connection manager window on the phone closes itself after
      6 s with an empty client list (the client enters the list only after
      the portal answered), and once that window is gone the service kills
      `--server` if it has run for more than 60 s
      (`should_start_server`), connection and dialog with it. Before the
      first connection: `sudo systemctl restart rustdesk`, then connect and
      answer within 3 min. After that the token makes the handshake 0.7 s
      and the window stays.
    - Not done: the keyboard (no key was typed during the count); nobody
      listened to the sound; the token after a reboot; a connection while
      locked or with the screen off; how the remote side looks. The
      `Failed to get capturer display info` the owner reported before any
      connection was logged is not attributed.
    - Left on the phone, and what it means: the restore token in
      `~/.config/rustdesk/RustDesk_local.toml` and in the permission store
      (`~/.local/share/flatpak/db/screencast`). RustDesk takes that screen
      without a dialog until the owner revokes it in the permissions of the
      system settings. The deb is in `~/rustdesk-dl/`.
- **Calls and messages** stay with GNOME Calls and Chatty, as on the Ubuntu
  images: on Plasma they are apps of another toolkit. Their call audio
  (`org.mobian_project.CallAudio`, which the device package diverts to
  `diting-callaudio`) does not depend on the desktop; not run.
- **No regulatory database**, as on the Ubuntu images (`cfg80211: failed to
  load regulatory.db` there too, read on 2026-11-28). Debian has
  `wireless-regdb`; it was left out to change one thing at a time.
- **NetworkManager** manages what the device package says (Wi-Fi, cellular,
  ethernet and usb0), as on Ubuntu. There it was Ubuntu's own list with usb0
  added; Debian manages every device by default, so the package's file is
  what sets the list. Debian's rmtfs ships no `rmtfs-dir.service`: the mask
  and the preset line for it do nothing.
- **The clock:** systemd-timesyncd gets Debian's pool servers first, then
  `ntp.aliyun.com` and `cn.pool.ntp.org` (device 0.7.38). Tried from China
  on 2026-11-28: three servers of `0.debian.pool.ntp.org` got no answer
  (timeouts at uptime 485, 496 and 506 s), and `ntp.aliyun.com` answered at
  547 s ("Initial clock synchronization"). The clock was 18 min 56 s
  behind until then, so everything the phone logged before that moment is
  that much too early; the journal of that boot is better read by uptime.
- **The image is bigger** than the Ubuntu one: about 5.5 GB of files (measured
  on the tree that was built up in steps) against 4.2 GB of `/usr` there.
  1857 packages. Most of it is what Plasma comes
  with on Debian: the Noto fonts (core and Chinese, 130 MB), Qt WebEngine
  for plasma-discover (225 MB), the two browsers (700 MB together). Left
  out on purpose: `unar` (a recommend of ark, which brought a GNUstep
  runtime and with it a compiler) and the three extra Noto font packages
  (600 MB).
- **Built on an x86_64 Debian 13 host under qemu-user.** Two defects of
  `main` showed there, fixed on this branch: `ci/Dockerfile` had no
  `libc6-dev-arm64-cross`, so the cross compiler took the host's headers
  (hexagonrpcd did not build), and the from-zero driver did not make the
  binfmt entry visible in the container. Three differences of Debian from
  Ubuntu, each found by a build stopping: apt reads a deb822 `Components:`
  line as space separated (a comma made it look for one component named
  `main,non-free-firmware`, and `apt-get update` only warned); dpkg lists
  the libraries under `/usr/lib` where `ldd` names them under `/lib`, so
  the ffmpeg build's list of runtime packages came out empty; and
  `initramfs-tools` only recommends busybox.
  - **The screen stopped auto-rotating after a reboot** (the owner,
    2026-11-29). Not the sensor: `iio-sensor-proxy` reported the turns.
    KWin auto-rotates the built-in screen only in its tablet mode (the
    output's `autoRotation` is `InTabletMode`), and it takes the device for
    a tablet only while a touch screen is there and no pointing device is
    (`tabletmodemanager.cpp`, `TabletModeTouchpadRemovedSpy::check`); the
    B.O.W Bluetooth keyboard and mouse had reconnected 152 s after the
    boot, and with the mouse KWin was out of the tablet mode
    (`tabletMode: false` on `org.kde.KWin /org/kde/KWin`), so the screen
    stayed as it was. The fix is `TabletMode=on` in the `[Input]` group of
    kwinrc: KWin stays in the tablet mode whatever is connected, and the
    screen turns with the mouse or without. Set by hand in the owner's
    `~/.config/kwinrc` (backup `kwinrc.before-tabletmode`) and
    `org.kde.KWin.reconfigure` made KWin take it; seen by the owner: the
    screen turns with the mouse connected. Checked with a stand-in for
    `net.hadess.SensorProxy` (a root service on the system bus that emits
    `PropertiesChanged` from a file): KWin followed every turn with the
    mouse connected, after the screen was off and on, after a lock and an
    unlock, and after a lock with the screen off. In the build since:
    the skeleton's kwinrc has the group, an account that exists already
    (a tree that goes on from an earlier build) gets the key
    (`build-rootfs.sh`), verify.sh looks for it in both; `ci/tests.sh`
    section 29. In the owner image built at 09:30 UTC that day, which has
    not been on the phone yet.
    **Still open: once the screen stopped turning again.** Between
    07:04 and 07:09 UTC that day, after the screen had been locked and
    off, the keyboard and mouse had reconnected while it was off, and it
    was unlocked: `iio-sensor-proxy` reported `left-up`, the screen stayed
    portrait, and it turned again only when the setting was switched to
    `auto` and back to `on` (each with `reconfigure`, which makes KWin
    re-evaluate). Since then it has followed the sensor. The stand-in did
    not reproduce it (lock, screen off and on, unlock), and a Bluetooth
    disconnect with the stand-in did not either. What stops KWin's sensor
    there is not known: `Workspace::aboutToTurnOff()` and
    `applySensorChanges()` are the only places that stop it, and
    `isAutoRotateActive()` is false only when the screen is not on, the
    policy is `Never`, or the tablet mode is off.
    **The second cause, found later that day: the sensor stream's
    life.** What KWin gets comes from `iio-sensor-proxy` (3.9 with libssc,
    the sensor core of the SLPI), and that streams the accelerometer only
    while some client holds a claim on it (`ClaimAccelerometer`); a claim
    lasts as long as the D-Bus connection that made it. KWin's sensor (Qt's
    `iio-sensor-proxy.orientationsensor`) claims when KWin starts and never
    again: when the proxy goes away its `serviceUnregistered()` stops the
    sensor. After a restart of the proxy nothing claims, so nothing comes,
    and the screen does not turn until KWin starts again (logging out is
    enough). KWin does follow what it is sent in that state: the plugin
    delivers `PropertiesChanged` readings whether its sensor is running or
    not (`propertiesChanged` calls `newReadingAvailable()` unconditionally),
    which the stand-in had shown. An agent restarting the proxy on the
    phone (07:12, 07:14, 07:48–07:57 UTC, while looking for the first
    cause) is what left it like that; the keyboard reconnecting was a
    coincidence. **So: do not restart `iio-sensor-proxy` in a session.**
    What a holder of the claim has to be, from the proxy's source
    (`iio-sensor-proxy.c`, commit 0085ddf) and from trying it on the phone:
      - A oneshot unit that calls `busctl call … ClaimAccelerometer` holds
        nothing: the claim ends when busctl exits. A reading seen after
        such a call is the last one, not a stream.
      - `monitor-sensor --accel` (shipped with the proxy) is a client that
        lives as long as it runs and claims every time the proxy appears.
        Its claim starting after the proxy had opened the sensor, three
        restarts gave a first reading 70 ms after the proxy appeared and
        the unit hardening of `diting-sensors.service` did not hinder it.
      - **A claim that arrives before the proxy has opened the sensor
        leaves it without a stream, for the clients that come later too.**
        Seen four times out of four with a watcher that was already
        running: the proxy answered "accelerometer appeared, undefined" and
        no reading followed, and a second client's claim started nothing
        either (only the hotplug path starts the stream for clients that
        claimed earlier, not the start-up path). A unit that is enabled at
        boot and claims as soon as the name appears would do exactly that,
        and would make things worse.
      - It must not start the proxy early either: the proxy is started by
        udev when the sensor DSP's FastRPC device appears, and looks for
        the sensors once, when it starts.
    So the holder would be `monitor-sensor` behind a wrapper that waits for
    `HasAccelerometer` to be true before it runs, without `Requires=` on the
    proxy. **Not made: the owner parked it on 2026-11-29** ("record it, do
    it later"). The unit that was tried (`diting-sensor-claim.service`) is
    not in the package. On the phone a transient unit,
    `diting-sensor-claim-run.service`, holds the claim for the boot that
    began on 2026-11-28 at 20:33 UTC only; the screen should turn in that
    boot with the keyboard connected, which nobody has confirmed by turning
    the phone. After the next boot KWin claims at its start, as in any
    boot, and the screen turns until the proxy is restarted.
- **The kernel log of that boot, one by one** (the owner asked about its
  many messages, 2026-11-28; times are uptime seconds). No oops, no hung
  task, no storage or GPU fault in it. Three kinds:
  - Failures, each its own entry above: `fastrpc … No session available`
    three times at 11.7 s (`diting-audiopd`; the three at 816 s were its
    restart by hand), and `Direct firmware load for regulatory.db failed`
    (no `wireless-regdb`).
  - At the sound card's suspend and hand-over: `soundwire sdw-master-2-0:
    clock stop deprepare wait failed:-110` (408, 422 and 1393 s), and after
    the second of them `cs35l41 … DSP1: Legacy support not available` for
    both amplifiers. That second one came four seconds after a PipeWire and
    WirePlumber were stopped and another PipeWire probed the card (`spa.alsa
    … Channels doesn't match (requested 64, got 2)`: the stack of the
    session taking over from the one that ran before the login, by the
    time; whose units those were was not looked up). The project's docs
    do not say whether the Ubuntu images log these too (the same kernel,
    so they should). Taken as harmless here; **no sound was played**, which
    is the test still to make.
  - Everything else is what these drivers print on any mainline sm8450
    device. `adreno: supply vdd not found, using dummy regulator` (and
    `vddcx`). `fb0: sys_imageblit/sys_fillrect: framebuffer is not in
    virtual address space`. `qcom-apm gprsvc: CMD timeout for [1001021]`
    (11.5 s; the known one of `docs/AUDIO-SPF.md`). `va_macro:
    qcom,dmic-sample-rate dt entry missing`. `Driver needs fixing: Unsorted
    reg_defaults` (rx_macro, wsa_macro twice). `qcom-soundwire: din-ports
    (0) mismatch with controller (1)`, `dout-ports (5) … (6)`.
    `snd-sc8280xp: Parent card not yet available, widget card binding
    deferred`. `ALSA: Control name '… MultiMedia1 Playback Volume'
    truncated`. `MultiMedia3 Voice: ASoC: no backend DAIs enabled` (14.7 s;
    PipeWire probing the voice front end, which has no route outside a
    call). The second `hci0: setting up wcn6855` (11.8 s, right after
    `MGMT ver 1.23`): bluetoothd bringing the controller up, which makes
    the driver download the firmware again. ` sde: sde1 … sde64` (17.4 s):
    the partition table of another LUN of the UFS being read (`sde`, 2.8
    GB; the root is `sda37`). `gcc-sm8450` and `sm8450-gpucc: Timed out.
    Forcing sync_state()` (21.7 s). `FAT-fs (sde7): utf8 is not a
    recommended IO charset` (439 s: udisks mounted that FAT partition for
    uid 0 and unmounted it 0.1 s later).
  - Not in that boot; asked about on 2026-11-29 from the next boot's log:
    `qcom-iris aa00000.video-codec: skip power collapse, wfi=0x0,
    idle=0x40000000, pcr=0x0, ctrl=0x40000001)` and `failed to suspend`
    after it, five pairs in that boot, at 3896–3898 s and 4043–4046 s
    (07:12:31–07:14:51 UTC). That is the idle suspend of the video core
    finding the firmware not ready to be powered down, as the entry in
    "Video encoding" below says of the Ubuntu images: the driver says so at
    error level, the autosuspend (1500 ms) is due again, and the core
    suspended by itself. It happened while the owner was on YouTube in
    Chromium and the Bluetooth keyboard and mouse reconnected; four hours
    later `runtime_status` of `aa00000.video-codec` was `suspended` and no
    more had come. Nothing to do, short of a kernel patch to lower the
    level of a message that is not an error.

## Open, device-confirmed

- **Charging state** (r44, patch 0091): the firmware reports the battery
  current as negative while charging, and upower 1.91 calls any battery with
  a negative `current_now` "discharging". The phone then showed discharging
  on the charger, and on 2026-10-15 at 2 % upower powered it off while it was
  plugged in. 0091 negates the value; DEVICE-TESTED on the stock fast charger:
  upower now reports charging, and unplugged discharging (-180 mA at 99 %).
  Not yet measured: charging from a low level (on 9 V / 1.16 A at 96 % the firmware reported
  USB type SDP, current_max 2 A).
- **GPU faults** still happen now and then: GMU HFI messages time out
  (`HFI_H2F_MSG_GX_BW_PERF_VOTE ... timed out`, a few per hour) and once,
  during a phone call, the GPU faulted (CP read of iova 0) and hangcheck
  started recovery. Before r44 (0090) recovery and the SMMU fault handler
  deadlocked on `gpu->lock`: phoc stayed in D state, the screen stayed dark
  and the power key did nothing until a reboot. With 0090 the GMU wait gives
  up after 1 s so recovery can finish; that path has not yet run on the
  phone. A second hang (under Waydroid) showed that recovery does run with
  0090 but the GMU never initialises again, so the screen still stays dark.
  Both hangs started when the GPU resumed from idle. r44 (0092) keeps the
  A730 powered for 1 s after it goes idle instead of 66 ms, as an
  experiment to make resumes rarer; whether it helps is not yet known.
- **Call audio** works in both directions on 3G calls, with Fluence echo and
  noise cancellation; calls start on the earpiece, the Calls app's speaker
  and mute buttons work (diting-callaudio replaces callaudiod, whose port
  switching cannot work here: PipeWire makes earpiece and loudspeaker, which
  share a PCM, exclusive profiles). Call volume is fixed: VCPM step 4 with
  volume boost (the calibration has steps 0..4; step 5 silences RX), and
  speakerphone calls run the amplifiers at Android's level (digital 0 dB,
  analog gain 17) while media keeps the -6 dB/minimum-gain setup; the
  owner finds speakerphone "enough, not very loud". During calls the volume
  keys set the amplifier level (earpiece up to +6 dB at minimum analog gain,
  loudspeaker up to +6 dB at analog gain 17 with the protection running); call and media volume are kept apart. Limits: the TX rate converters are fixed at 16 kHz (wideband) because VCPM
  does not apply the per-rate calibration entries, so narrowband (8 kHz)
  calls are untested; calls fall back to 3G (no VoLTE/IMS). The voice
  topology and ADSP modules come from the local firmware package; without
  it (or without fastrpc-diting) calls have no audio.
- While a call runs, media playback (MultiMedia1) is taken off the
  loudspeaker; media that is playing at the very moment a call starts can
  keep the speaker graph from attaching to the call.
- Ubuntu's `q6voiced` (qcom-phone-utils) and `wys` (phosh-phone) are for
  other platforms (q6voice); device-xiaomi-diting masks them.
- The ADSP audio PD can be created once per ADSP boot: diting-audiopd.service
  is started by udev and not restarted automatically.
- **Microphones** work (two analog mics, device package 0.5.1); the earpiece
  (top amplifier switched by gpio52) is not used yet.
- **Camera**: only the rear ultrawide (S5K4H7) works so far: raw capture and
  libcamera (simple pipeline, software ISP, 30 fps, patched libcamera with an
  S5K4H7 sensor helper). No colour tuning (CCM) yet, and auto exposure stops at
  one frame time (33 ms), so dim rooms stay dark. Its register tables come from the phone's vendor partition
  (`device-data/camera`, see tools/camera) into the local firmware package.
  The main camera (S5KHP1, 200 MP, MIPI C-PHY) streams too (libcamera camera
  2, 30 fps at 4096x3072) with contrast autofocus in the patched libcamera
  (continuous by default, about 3 s per scan; LensPosition is a 0..100
  scale, not dioptres). No colour matrix (CCM) yet. The video codec (iris/venus) has no SM8450/SM8475
  support in mainline: no hardware HEVC encode/decode; AV1 is not in this
  SoC's hardware. Front (IMX596) and macro
  (GC02M1) have no driver yet. The login screen's PipeWire also opens the
  cameras.
- **Sensors**: accelerometer (rotation), gyroscope, magnetometer/compass,
  light and proximity work through the SLPI (libssc + iio-sensor-proxy 3.9);
  the screen turns off at the ear during calls (owner-tested). The
  SLPI's `sns_registry` remote interface is not provided (answered with an
  error, harmless). Debugging: `adsp_diag --base 192` reads the SLPI's log.
- **Suspend efficiency**: suspend/resume works, but `qcom_stats` never shows
  CXSD/AOSD/DDR residency (counter layout on SM8475 unverified) and the drain
  test was inconclusive. While charging, ADSP glink notifications wake the phone
  after a few seconds. On battery the modem's QMI indications (network
  status) wake it every now and then (ftrace: ipcc/glink-smem as the first
  interrupt after resume); in 60 s RTC tests it slept the full period in about
  half of the cycles. ModemManager does not ask the modem to suppress them
  while the screen is off (Android does). None of this is on the phone's
  normal path: it does not auto-suspend by design
  (`diting-always-online.service`, `docs/ALWAYS-ONLINE.md`), and the owner
  confirmed on 2026-11-26 that that is intended. One manual deep suspend
  that day, on USB charge, with the three `qcom-battmgr` supplies no longer
  wakeup sources: 25.05 s of sleep, ended by something other than the RTC
  alarm set for 60 s. The waker was not looked for.
- **Phone stayed awake after a wake-up from sleep** (fixed in device package
  0.7.15, kernel r45): the ADSP charger firmware sends a Xiaomi status
  message (opcode 0x50) every 480 s, and it ends deep sleep (5 of 5 traced
  wakes on 2026-10-15). GNOME turns the screen on for a minute after every
  resume and then does not suspend again until the phone is used, so the
  phone stayed awake with the screen off for 20-80 minutes and got warm.
  `diting-resuspend` (a system-sleep hook and service) suspends again 20 s
  after a resume unless a key was pressed, any input device reported an
  event, something inhibits sleep, or a call is active. Switch it off with
  `sudo systemctl mask diting-resuspend.service`. Kernel patch 0093 drops
  the 0x50 message (it used to complete the ack of a pending battery
  request); the message still wakes the phone.
- **Screen lit up at every automatic wake-up** (fixed in device package
  0.7.16 + patched phosh, `make phosh`): phosh and gnome-settings-daemon
  turned the screen on at every resume, so it lit up for 20 s every
  8 minutes. The system-sleep hook now creates `/run/diting-resuspend.dark`
  when no power or volume key was pressed during suspend; the patched phosh
  then keeps the outputs off. The power key, an incoming call or a
  notification that wakes the screen still turn it on. Input while the
  screen stays off (a touch in a pocket) no longer keeps the phone awake.
  DEVICE-TESTED 2026-10-21 with an RTC wake: screen off (DSI `dpms` Off)
  for the whole wake, suspended again after 21 s. Power-key wake from sleep
  not yet owner-tested. An archive phosh with a higher version replaces the
  patched one; then the screen lights up again.
- **SLPI handover messages**: `qcom_q6v5_pas 2400000.remoteproc: Handover
  signaled, but it already happened` floods the log (rate-limited) in bursts
  of about 90 s at ~8/s, after boot and after some resumes: the sensor DSP
  toggles its smp2p ready and handover bits. Sensors keep working. The
  smp2p sleep state entry that the vendor kernel exports to the SLPI (r46,
  0095/0096) does not stop it; cause unknown.
- **Fixed in device package 0.7.10/0.7.11**: calls had no audio since kernel
  r30 (libadsprpc used the system dma-buf heap; the audio PD now uses the
  fastrpc allocator); mobile data was lost after every suspend (ModemManager
  removed the modem; now quick suspend/resume) and ModemManager 1.25.95
  crashed re-creating the data link after a resume (local rebuild with the
  upstream fix, pinned; the phone ran two days without that fix in November
  2026, see the 2026-11-24 section at the end). Kernel r40 (patch 0085): the
  fastrpc driver lost
  one DSP request per suspend (the freezer interrupted adsprpcd's listener
  wait), so the first voice-graph opens after N suspends failed and calls
  had no audio; owner-tested call after 3 suspends with audio. Kernel r41
  (patch 0086): the bottom speaker was silent whenever the speaker
  protection firmware ran (its second receive slot repeated its own channel;
  the vendor layout gives RX2 the other channel).
- **Wi-Fi 5 GHz** (fixed in r42 / firmware 0.9.4): ath11k used the generic
  board-id-255 entry of Ubuntu's board-2.bin (another design's RF setup):
  no 5 GHz networks at all and one stream on 2.4 GHz. Ubuntu's default
  WCN6855 firmware rejects the phone's own board data. Kernel r42 (patch
  0087) loads WCN6855 firmware from the nfa765 directory on this phone;
  firmware-xiaomi-diting puts the firmware Android uses there under
  updates/ (amss20.bin, WLAN.HSP.2.0.c2, with m3.bin), plus a board-2.bin
  with bd_l12gl.elf (the file Android loads) and this phone's MAC from
  persist (the Xiaomi board data has none). Without the firmware package
  Ubuntu's nfa765 firmware runs with the generic board data (2.4 GHz).
  After a clean boot: both chains receive (5 GHz [-57, -66] dBm), TX
  866 Mbit/s, no lost frames; owner speed test on the vendor firmware
  (before the reloads) over 400 Mbit/s.
  Repeated ath11k module reloads (about 20 in one boot, with PCIe AER
  timeouts) left the chip with one deaf chain per band and 80-90 %
  transmit failures until a reboot: do not judge Wi-Fi after reloads.
- **Wi-Fi band choice** (device pkg 0.7.13): wpa_supplicant roams within a
  network only to a stronger access point (background scan every 300 s
  while the signal is above -65 dBm), so after a room with weak 5 GHz the
  phone stayed on 2.4 GHz next to the router. diting-wifi-band-steer scans
  once a minute while on 2.4 GHz and roams to the same network's 5/6 GHz
  access point at -72 dBm or better; device-tested 2.4 GHz -> 5180 MHz,
  link 1921/1441 Mbit/s (160 MHz, 2 streams).
- **Wi-Fi throughput** (r43, patch 0089): all ath11k data path interrupts
  arrive on CPU 0 (multiplexed PCIe MSI, affinity fixed), so receive
  processing ran in softirq on that little core (ksoftirqd/0 91 %) and
  TCP downloads reached about 210 Mbit/s on a 1921 Mbit/s link (657 with
  Wi-Fi power save off). Threaded NAPI moves the rings to kthreads on
  other cores: 888 Mbit/s from a gigabit-wired PC with power save on
  (857 off), i.e. the wired side's limit.
- **Speaker protection** runs: the CS35L41 protection firmware (Cirrus CSPL)
  with this unit's factory calibration from persist/audio/crus_calr.bin
  (top 5.90 ohm, bottom 7.12 ohm), set up by diting-speaker-protection at
  boot (needs firmware-xiaomi-diting >= 0.7.3, otherwise the plain ASP path).
  With it running, media plays at Android's level (digital 0 dB, analog gain
  17; owner listening test: correct); without calibration the speakers stay
  6 dB lower at minimum analog gain.
- **phoc mode switching** needs the patched phoc (`make phoc`, pinned); with
  Ubuntu's phoc every refresh-rate change reverts to 60 Hz.
- **Shutdown**: `gnome-session-init-worker` ignores SIGTERM; session scopes get a
  5 s stop timeout (device package) instead of the 90 s default.
- `disp_cc_mdss_mdp_clk_src: rcg didn't update its configuration` warning at
  boot (harmless so far).
- `systemd-networkd` runs next to NetworkManager.

### Video encoding: enabled since 0119–0129, with limits (2026-11-26)

The iris encoder is registered again (driver-fix with patches 0119–0129, on
the phone since 2026-11-26 18:18): `/dev/video1`, "Iris Encoder", a V4L2
stateful encoder - `h264_v4l2m2m` and `hevc_v4l2m2m` in ffmpeg. GStreamer
has no element for it; the VA-API encoder is `qcom-va-driver` (below, and
not switched on for the browsers). What the encoder did
in r35, and what ended it, is under "Fixed" below. Read on the phone: H.264
and HEVC at 720p30, 1080p30, 1080p60 and 4K30, every frame sent is in the
stream (decoded in software and compared with the source: PSNR 39-46 dB);
two encoders at once; an encoder next to a hardware decoder, the decoder's
output unchanged; CBR at 4 Mbit/s, 300 frames; 1800 frames in one go. The
kernel log had nothing new through all of it. Limits:

- **The stock ffmpeg crashes at random when the frame height is not a
  multiple of 32.** The encoder negotiates its input buffer for the padded
  height (736 lines for 720) and the stock ffmpeg copies that many rows from
  the frame it is given, past its end: whether that faults depends on where
  the frame was allocated. On 2026-11-26, 10 of 15 runs at 720p, 1080p and
  960x540 ended with SIGSEGV (exit 139) before the first frame, the other 5
  encoded the same input correctly; the kernel log says nothing. With the
  input padded first (`-vf pad=1280:736` for 720p) every run passes, and the
  stream then has the padded height. **Read from the coredump that
  evening**: `avcodec_send_frame()` → the encoder handing the frame to the
  driver → `memcpy`, faulting on a read at the first byte past the frame's
  buffer, into a V4L2 buffer of 1280x736 (the mapping of `/dev/video1`).
  4 of 10 runs that evening crashed, 0 of 6 with the input padded. The
  driver reporting the aligned size is upstream's own behaviour
  (`iris_venc_s_fmt()`, the same on the tablet). **The fix is in the
  tree**: `packages/ffmpeg-diting` carries liuqin-linux-kit's patch 0001
  (the visible rows only, the chroma after the padded luma); its static
  build, on 2026-11-26 still a small static one, went through 80 of 80
  encodes with the input not padded (`ci/FFMPEG.md`). Rootfs images built from 2026-11-27 on have it in
  `/usr/local/bin`, ahead of the archive's on every PATH; until such an
  image is flashed, pad the input for the stock one.
- **The stock ffmpeg loses the last frames of a stream at times**: 2 to 5
  of 60 in 7 of 80 runs on 2026-11-26, 2 to 13 of 900 in longer runs,
  with nothing in the kernel log. Its encoder wrapper gives up at the
  drain while packets still hold the capture buffers; the kit's patch 0003
  (in `packages/ffmpeg-diting`) is for that - 0 of 80 there.
- Forced keyframes: `V4L2_CID_MPEG_VIDEO_FORCE_KEY_FRAME` since 0137 (the
  gen2 half of the upstream patch; on the phone since the reboot at 14:05 on
  2026-11-27, as the module alone in `updates/`). An IDR lands where it is
  asked for and brings its own SPS and PPS: by ffmpeg every 30 frames, at
  named times, by an expression, and on every frame of a stream. What it took
  to make that reliable is in the VA-API driver, below (patch 0003).
- The HEVC level is not constrained by the driver (H.264's is, by 0128).

The default VA-API driver **through `qcom-va-driver`** (2026-11-27; the
default since 2026-11-28). Radxa's reference implementation (MIT) at
`ee8622c` with four patches of ours (`packages/qcom-va-driver/patches`),
built by `make qcom-va-driver`, in the rootfs (`docs/VIDEO_ENCODE.md`, which
was the evaluation and is now the record). Since
`1.1.1+gitee8622c-0diting6` it is installed as `msm_drv_video.so` as well,
the name libva derives from the msm DRM driver: every program gets its
encoder and its decoders with nothing set. `libva-v4l2-stateful` gives that
name up at the same time (`0diting4`), keeps only `v4l2_drv_video.so` for
snap Chromium's own copy, and depends on this package. On the phone as
`0diting6` and `0diting4`. Until 2026-11-28 it was `qcom_drv_video.so` and
nothing else, picked with `LIBVA_DRIVER_NAME=qcom`, and the default was
`libva-v4l2-stateful`. Read on the phone (the tables are in
`docs/VIDEO_ENCODE.md`, section 12):

- `vainfo` lists `VAEntrypointEncSlice` for H.264 (Constrained Baseline,
  Main, High) and HEVC Main. 74 streams, one session each - one GOP, CQP, CBR
  and VBR, 130x130 to 4K, H.264 and HEVC - came out complete, and the kernel
  log had nothing through all of it.
- **Upstream's rate control does not work on this firmware.** The driver
  pairs a coded buffer with its frame by the V4L2 timestamp, and made that
  the frame number in microseconds. The firmware budgets its bits by the
  stamps it is given and read those as a million frames a second: CBR came
  out at 734 kbit/s whether 1, 4 or 20 Mbit/s were asked for, and 681 with
  the largest QP capped at 42, so it sat at the top of the QP range; VBR at
  4 Mbit/s gave 911. Turning off every other control the
  driver sets changes nothing. Patch 0001 stamps the frames a frame apart
  instead: CBR at 4 Mbit/s then gives 3977, VBR at 4 Mbit/s 4143, and 20 Mbit/s
  13784, which is where the content runs out of detail (20 asked for, at
  QP 24 the same source takes 5).
- Patch 0002 takes a new bit rate and frame rate while the session runs,
  which upstream refused ("changing encoder settings requires a new
  context"): the pipeline is drained, then the controls are set.
  `qcom-va-driver-tests` has `rate-change` for it.
- The upstream tests pass as they are, with 0137 on the phone and these
  patches: `api-smoke`, `ffmpeg-smoke.py` (9 cases), and `async`, 20 runs in
  H.264 and 10 in HEVC without a failure. Before 0137 each stopped at the
  second key frame (`encoder S_CTRL: Invalid argument`).
- **A requested key frame came one frame late, now and then** (2026-11-27).
  In five sessions of about 4900 requests the firmware encoded the requested
  frame as an ordinary P picture and made the next one the IDR, with SPS and
  PPS; the stream then differed from another run of the same frames at that
  key frame and the three after it, and nowhere else. It happened with the
  driver as upstream ships it too, and in sessions that wait for every frame,
  so neither our patches nor the queue depth are the cause. It is how `async`
  came to fail in three of 80 runs. The kernel writes the property and the
  buffer to one command queue, in order, and does not wait for the firmware
  to take a property, so the driver pauses a millisecond between the request
  and the frame (patch 0003). Since: 500 rounds of `async-dump` and the 30
  `async` runs above, 13,000 requests, without one - at the old rate 13 were
  due. A pause is a mitigation, not a proof of what goes on in the firmware.
- **Frames in I420 are taken, as of patch 0004** (2026-11-27). FFmpeg, and
  with it RustDesk and every other client built on libavutil, uploads a
  frame from memory by having the driver make surfaces with their pixel
  format set to I420 and writing the three planes straight into them. The
  driver as upstream ships it made NV12 surfaces only and refused those
  ("surface pixel format does not match RT format"), so with it RustDesk
  could not have opened its encoder. An I420 surface is now the allocation
  an NV12 one always had, read as three planes: the client writes in place
  and converts nothing, and the encoder interleaves the chroma on the way
  to the hardware. It is offered for encoder configs only: decoders and
  the video processor still take NV12 and P010, and an I420 surface cannot
  be exported. Read on the phone with ffmpeg 8.0.1, by the settings RustDesk
  gives `h264_vaapi`, `testsrc2` uploaded as I420: 169 fps at 720p, 120 at
  1080p, 96 at 2340x1080, and the bitstreams are byte for byte those of
  the same frames uploaded as NV12. `qcom-va-driver-tests` has
  `i420-surface` for all of this.
- **It is the default driver since 2026-11-28** (`0diting6`, the owner's
  decision), read on the phone with nothing set. `vainfo`: four profiles
  with an encoder and seven with a decoder, as with
  `LIBVA_DRIVER_NAME=qcom`; under `v4l2` the old driver still answers, with
  no encoder and seven decoders. The package's tests open the default driver
  and pass as they are: `api-smoke`, `i420-surface` in H.264 and HEVC,
  `rate-change` three ways, `async` 20 runs and `async-dump` 20 rounds
  without a difference. ffmpeg decodes the seven clips of the regression
  frame for frame as software does, 10-bit included, and encodes `testsrc2`
  at 1999 kbit/s in H.264 and 1996 in HEVC for 2000 asked; one command that
  decodes H.264 and encodes HEVC, both in hardware, takes 150 frames of
  1080p in 1.8 s. The kernel log had nothing through all of it
  (`liqin-study/raw/vaenc-eval/default-driver-2026-11-28/` of the workspace).
- **No video processor in this build of the driver.** The package is
  configured without the GPU copy and without the CDSP and Vulkan backends,
  so `VAEntrypointVideoProc` is not there and ffmpeg's `scale_vaapi` fails
  ("Failed to create processing pipeline config: 12"). Scaling and a
  10-to-8-bit conversion go through the CPU:
  `hwdownload,format=p010le,scale=1920:1080,format=nv12,hwupload` (4K Main10
  to 1080p H.264: 150 frames in 8.2 s).
- Decoding through it, read with ffmpeg against a software decode: H.264,
  HEVC and VP9 at 8 bit frame for frame identical, 720p to 4K, with B frames,
  on a seek, three seeks in one process, and two decoders next to an encoder.
  **10-bit (HEVC Main10, VP9 profile 2) comes out as P010, identical to
  software**, which `libva-v4l2-stateful` cannot (next section). A stream cut
  mid-frame: the frames before the cut are identical, the damaged one
  differs from software's version of it (the old driver drops it).
- **Snap Chromium loads it** (libva 2.23 of the mesa-2604 content snap,
  libstdc++ 6.0.35), and with
  `--enable-features=AcceleratedVideoEncoder` WebCodecs picks the hardware
  encoder by default (`hardwareAcceleration: "no-preference"`): the GPU
  process logs "Initializing VAVEA" and goes to `kEncoding`. **It cannot hand
  it a frame from memory, and will not on this GPU as things are.** A frame
  that comes from memory - a canvas, an I420 buffer, a camera - has to go
  into an NV12 GPU buffer first, and Chromium has that buffer made through
  GBM: under Wayland only for a format GBM reports for scanout, and on every
  Linux backend only as a buffer GBM or the client provides. GBM on this
  phone cannot make NV12 at all: `gbm-probe` in `liuqin-study/scripts` of the
  workspace asks the libgbm of the host (Mesa 26.0.8) and of the snap
  (26.0.4), and both say no to scanout, to linear, and to linear with
  rendering, while they make and map an XRGB8888 buffer. So
  `VideoEncodeAcceleratorAdapter` logs "Unable to create a mappable shared
  image" and falls back to OpenH264, which is what the page's numbers then
  are. Chromium's VA encoder does have a way with frames in shared memory
  (`CreateSurfacesForShmemEncoding`) that needs no GBM, but the adapter picks
  GPU buffers for it on Linux and has no switch for it. Out of this tree's
  hands: it takes NV12 from GBM in Mesa's msm driver, or a change in
  Chromium. Headless Chromium does not touch VA-API at all.
- Initializing the driver opens and closes every `/dev/video*` node, five
  times in all (`/dev/video-dec0` is matched by the glob as well as
  `/dev/video4`). Twice that day, each time just after `vainfo` had run
  (once right after the package was installed, once at the start of a test
  run), the video core did not go back to idle at once: the kernel log said
  "skip power collapse ... failed to suspend" every second and a half, 14
  times in 42 s the first time and three the second. Other runs of the same
  kind, and 56 processes in a row that only initialized the driver, were
  followed by a clean suspend, and so was every real encode session. The
  core suspended by itself each time. What the message means, read from
  the driver's source (2026-11-28): the runtime PM's idle suspend,
  `iris_hfi_pm_suspend()` in `iris_hfi_common.c`, asks
  `iris_vpu_prepare_pc()` in `iris_vpu_common.c` whether the firmware
  is ready to be powered down (PC_READY, the WFI bit and the idle bit
  together); when it is not, the function prints "skip power collapse"
  - at error level - and returns `-EAGAIN`, and the autosuspend is
  simply due again. A browser initializes once; one such pair was
  logged at 02:34:01 after an afternoon of YouTube, and a decode run
  three minutes later was clean.

### Browser video decoding (VA-API over V4L2)

Which driver a browser decodes with, since 2026-11-28:

- **Firefox** (161, Mozilla's deb) uses the host's default driver, which is
  now `qcom-va-driver`; a default pref (`firefox-vaapi.js`, still shipped by
  `libva-v4l2-stateful`) makes it try hardware decoding on this GPU. Read on
  the phone with nothing set, H.264 1080p: the decoder held open by Firefox,
  the driver reporting 31 frames a second, and the picture the page drew the
  same as with the old driver. Firefox drops 7-8 per cent of the frames in
  the first seconds of a page with either driver (27 of 346 at 12 s with
  this one, 23 of 345 with the old one).
- **A deb Chromium** (156.0.8078.108-1xtradeb1.2604.1 from `ppa:xtradeb/apps`,
  installed by hand on 2026-11-28 at the owner's request; Ubuntu's archive
  has only the package that installs the snap) reads the host's libraries,
  so it uses the default driver as well. `/etc/chromium.d/zz-diting-vaapi`
  gives it the flags the snap gets from `~/.chromium-browser.init`
  (`--ozone-platform=wayland` and the VA-API features); written by hand, not
  packaged yet. Read with the page drawing the video to a canvas and posting
  it, with nothing set and with `LIBVA_DRIVER_NAME=qcom` before that: H.264
  1080p, HEVC 1080p, HEVC Main10 4K, VP9 1080p and VP9 profile 2, each at
  29-30 frames a second with no frame dropped and the picture that of a
  software decode - 10-bit 4K included, which `libva-v4l2-stateful` cannot.
  With the old driver through the same deb, H.264 decoded in hardware too.
  The on-screen keyboard works with it: a Wayland protocol trace of one
  launch from phosh (2026-11-28 01:51) has the window take keyboard focus
  and Chromium enable and disable text-input-v3 as fields take and lose it.
  `--enable-wayland-ime` is not needed: this version enables the Wayland
  input method by default (`IsImeEnabled()` in
  `ui/ozone/platform/wayland/host/wayland_input_method_context.cc`).
  **YouTube, 4K60 VP9** (Big Buck Bunny, quality forced to 2160p60, read
  through DevTools' media domain): `kVideoDecoderName
  VaapiVideoDecoder`, `kIsPlatformVideoDecoder true`, vp9 profile0,
  3840x2160; 1,445 frames in 25 s, 60 a second, 2 dropped. The low
  levels it starts with came as AV1, which this SoC has no decoder for
  and `Dav1dVideoDecoder` takes in software - the usual case for a
  phone-sized window, where YouTube never asks for 2160p.
- **AV1 in software is not what stalls YouTube** (2026-11-28, 02:38-02:57,
  after the owner asked whether AV1 could not be decoded in software: a
  video had shown nothing for seconds, tens of seconds and minutes while
  data kept arriving). Left to itself in a phone-sized window, YouTube
  starts that day's video as AV1 854x480: `Dav1dVideoDecoder`,
  `kIsPlatformVideoDecoder false`, first frame 3-4 s after the
  navigation, 30 frames a second, 6-8 dropped in 75 s, the whole browser
  at 40-190 per cent of the eight cores. The same video with the quality
  forced to 1080p held 27-35 frames a second at 100-170 per cent. Local
  clips then, with no network in the way (10 s, 30 fps, cut by
  `liqin-study/scripts/phone-av1-gen.sh` and played by
  `phone-av1-local.py`; simple content, scaled from the H.264 test
  clip), frames a second: AV1 1080p 32, 1440p 33, 2160p 33, none dropped
  and not one interrupt from the video core; VP9 1080p and 2160p in
  `VaapiVideoDecoder` 32 and 33. So software AV1 keeps up to 2160p30 on
  simple content; real footage is heavier, and 2160p60 was not
  measured. (The CPU percentages written here first - 83, 156 and 233
  per cent against 17 and 22 for hardware - were the mean of seconds
  1-5 with the startup in them, not the steady cost; see the next
  note.) Chromium tells pages that AV1 is "supported, smooth, not
  power efficient" at 1080p and at 4K60 alike, which is why YouTube
  picks it for the low levels.
- **The frames AV1 does drop in software are not the VA-API driver's
  doing either** (2026-11-28, 03:08-03:42; the owner found 6-8 dropped
  in 75 s at 480p unreasonable and asked for a trial with "the version
  that is not ours"). "Not ours" on this phone is the distribution's
  state: libva 2.23 is Ubuntu's package and Mesa 26.0.8 ships no driver
  for this GPU (r600, radeonsi, nouveau, virtio_gpu and d3d12 only), so
  under the `msm` name there is nothing and `vaInitialize()` fails - no
  hardware decoding for any codec. Two ways of getting there were
  compared with the installed state (A). B: libva's driver path pointed
  at an empty directory for the probe browser only
  (`LIBVA_DRIVERS_PATH=/nonexistent`; `ab-lib.py`,
  `local-drop-ab.py`, `yt-drop-ab.py` of the workspace). B-real: the
  three files moved aside (`msm_drv_video.so`, `qcom_drv_video.so`,
  `v4l2_drv_video.so`; `phone-va-restore-trial.sh`), hashes compared
  before and after. B was checked each time by what the GPU process
  held - none of our libraries mapped, no decoder device open, and VP9,
  hardware in A, decoded by `VpxVideoDecoder` in software. Clips from
  127.0.0.1 (30 s, 30 fps, trivial content), frames dropped, A against
  B: with the phone quiet (AV1 480p in three runs of each) 0 against 0
  every time, AV1 1080p 0 against 0, 30 frames a second; with the phone
  busy (03:17-03:19, the same clips costing the browser 20-50 times
  what they cost in the quiet runs) AV1 480p 7 against 10, AV1 1080p 2
  against 2, VP9 15 in hardware against 0 in software. YouTube itself,
  the quality left to YouTube (AV1 854x480 in `Dav1dVideoDecoder` every
  time): A 0 of 2,387 frames in 80 s (03:32) and 0 of 2,707 in 90 s
  (02:40), against the 6-8 of 2,250 at 02:38; B 32 of 3,422 in the busy
  quarter of an hour (03:15), B-real 0 of 2,314 in 76 s (03:40). So the
  drops follow what else the phone is doing, and are the same without
  our driver. Three things kept as they are. CPU percentages from these
  probes are not comparable between runs: the same clip cost the
  browser 3 per cent in one run and 25 in another. One early B run
  (03:11) reported `VaapiVideoDecoder` for VP9 although none of our
  libraries was mapped when it was inspected afterwards - not
  explained; every B run after it was checked by the decoder device
  and decoded VP9 in software. And the flags that were to keep the
  probe's pages from losing the DNS lottery
  (`--dns-over-https-mode=secure`,
  `--dns-over-https-templates=https://8.8.8.8/dns-query`) did not: of
  seven B pages six still did not open.
- **A video on YouTube taking long to start was the owner's network, not
  the browser or the driver** (2026-11-28). The Wi-Fi connection hands
  out 223.5.5.5 and 223.6.6.6, and for `*.googlevideo.com` their answers
  are a lottery: the same name answered `69.63.181.12`,
  `199.59.148.147`, `104.23.124.189`, `128.242.240.125` in one lookup
  and a Google address in the next. In Chromium's own timing the video
  chunks split accordingly: those that reached a Google address fetched
  50.9 MB in 4.4 s and 31.5 MB in 2.7 s; those that reached a bogus one
  took 10.3-11 s for 0 bytes, and the player waits for them before it
  tries another node. Without a browser, `https://<node>/generate_204`
  to eight cache nodes: the four that resolved to Google addresses
  answered in 0.09-1.0 s, the four that resolved to bogus ones failed
  (5.4 s timeout, or TLS reset); the same four forced to the address
  Google's DoH gives answered in 0.13-0.9 s. `www.youtube.com` itself
  resolved to Google every time in those tests, which is why the page
  opened and the video did not. Google's DoH is reachable from this
  network by name and by address (`https://dns.google/dns-query`,
  `https://8.8.8.8/dns-query`, five of five each). Not changed: the fix
  belongs in the router's DNS or in Chromium's "Use secure DNS"
  setting, and the owner has not said which.
- **The same lottery keeps the page itself from opening** (2026-11-28,
  02:34-02:55, read from Chromium's own network log, `--log-net-log`,
  with `liqin-study/scripts/netlog-peek.py`; the probe is
  `yt-stall-probe.py`). Eight attempts of a probe browser with a fresh
  profile to open a watch page: four played, four stayed on the error
  page, one of them for the whole 90 s. In that one nine names were
  looked up at start and six were answered with addresses outside
  Google's ranges - `www.youtube.com` to `69.171.235.22` (Facebook);
  `redirector.gvt1.com` and a `gvt1-cn.com` node to `58.63.233.33` and
  `.69`; `update.googleapis.com`, `dl.google.com` and
  `safebrowsing.googleapis.com` to `113.108.239.161` and `.225`. The
  request for the page was tried four times (from 0.5, 12.8, 28.7 and
  69.8 s after start), each ending after about 11 s with
  `ERR_CONNECTION_CLOSED` in the TLS handshake: twenty connection
  attempts, every one to `69.171.235.22`. The bad answer stays in the
  browser's cache, so trying again asks for the same address. In the
  launch that played at 02:47, `www.youtube.com` and the three video
  nodes had drawn Google addresses and 9 of the 20 names looked up had
  not (`dl.google.com`, `fonts.googleapis.com`, `fonts.gstatic.com`,
  `www.gstatic.com`, ...). That is "downloading but nothing plays for
  minutes": whatever loses the lottery waits, whatever wins it keeps
  arriving. The stall the owner described at 02:29 fits this and not
  AV1: by 02:30 the browser was playing in hardware (205 interrupts a
  second from the video core, the whole browser at 109-119 per cent),
  and four of the eight pages opened the same night lost the lottery
  the same way. `https://8.8.8.8/dns-query` answered with Google
  addresses and the certificate `CN=dns.google` again at 02:58. Still
  not changed: the owner's decision.
- **PCIe correctable errors from the Wi-Fi chip were ASPM L0s** (found and
  fixed 2026-11-28, patch 0138; the first note of that day, that they "are
  not the problem", was right about their effect and wrong in leaving it
  there). The owner saw
  `ath11k_pci 0000:01:00.0: PCIe Bus Error: severity=Correctable, type=Data
  Link Layer, (Transmitter ID) ... [12] Timeout` - Replay Timer Timeout in
  the chip - and the root port logs the other half, `(Receiver ID) ...
  [ 6] BadTLP`. They are correctable - no uncorrected error, no ath11k
  reload or reset, no Wi-Fi disconnect - and the link keeps its speed
  while they happen. They follow how often the link leaves its low-power
  states, not the amount of data: six downloads of 100 MB with pauses gave
  none; 4 MB bursts with gaps of 30 to 100 ms gave 3 to 4 per 100 s (11 in
  300 s), the same with the L1 substates off, and none in 200 s with ASPM
  off through the policy. The kernel enables L0s and L1 on the links of a
  devicetree platform by default (`ASPM: default states L0s L1` at every
  boot) and the driver asks for every state; the stock device tree of the
  phone says `qcom,no-l0s-supported`, and upstream disables L0s for
  sc8280xp, sa8540p and sa8295p for the same two errors on the same Wi-Fi
  chip in the ThinkPad X13s (Johan Hovold, 2024: Qualcomm confirmed that
  the PHY configuration there is not tuned for L0s). Patch 0138 gives
  SM8475 PCIe0 its own compatible and the configuration with `no_l0s`, as
  sc8280xp has. On the phone since 2026-11-28 05:18: the link is `ASPM L1
  Enabled` on both ends with the L1 substates on, and the burst pattern
  gives 0 in 300 s. Left: PCIe1 has the same property in the stock tree
  and nothing on this phone; the L1 substates run on the upstream timings,
  not on the vendor's 5 ms timeout. `release/driver-fix-batch6-pcie-l0s/`.
  Different from the 80-90 per cent transmit failures after ath11k
  reloads (above): those were after reloads, there were none.
- **`[drm:dpu_crtc_get_vblank_counter [msm]] *ERROR* no encoder found for
  crtc 0` is a message, not a fault** (2026-11-28; twelve lines in the
  five hours since boot, two under the PCIe lines the owner sent).
  `dpu_crtc_get_vblank_counter()` in `drivers/gpu/drm/msm/disp/dpu1/
  dpu_crtc.c` looks for the encoder attached to CRTC 0; when the CRTC's
  current state has none it prints this and returns 0 - the frame
  counter the vblank path asked for comes back as zero, nothing else
  happens. The first three moments are windows coming up: 21:27:24 and
  six at 21:27:30 around the first unlock, 21:29:47 as Firefox started
  from phosh; 21:42:11 came nine seconds after a modeset, 21:55:17 with
  nothing logged beside it; 02:06:36 and 02:13:07 as probe windows
  appeared, phoc logging `Atomic commit failed: Device or resource busy`
  eight seconds before the last. A function trace of the 15 s after
  another window came up (02:25) caught 844 calls of the function,
  every one from the vblank interrupt path, and none printed the
  message. So the caller is not pinned down; what is known is that it
  has nothing to do with the network or with video decoding, and that
  the first version of this note - the display going on and off - was
  wrong: none of the twelve is within 3 s of phoc turning the panel
  off.
- **The first three launches of the deb from the desktop crashed**
  (2026-11-28, 01:21-01:23); later ones from the same icon ran (01:40,
  01:51). Each died about 1.3 s after start. The three dumps Chromium kept
  (`~/.config/chromium/Crash Reports/pending`) are one crash: SIGSEGV at
  address 0 in the browser process's main thread, in a task the GLib main
  loop dispatches (`chromium+0x10ccd9cc`, called from `+0x10ccd908`). There
  are no symbols to name it - the PPA ships no debug symbols - and it was
  not reproduced: 25 launches from a shell, with and without the flags the
  snap had, with a fresh profile and with the default one, under phosh's
  environment and its activation token, under its file-descriptor limit,
  and through `gio launch`, all ran. Left unexplained. **Not the desktop
  launcher's doing, though:** at 02:34:35 the same day a probe browser
  started from a shell with a fresh profile, to time a YouTube page,
  died 0.6 s after start, before it had navigated anywhere, with the
  same two addresses (`chromium+0x10ccd9cc`, called from
  `+0x10ccd908`; main thread, GLib dispatch, `x0 = -4`). The twelve
  probe launches after it that night ran. (A browser started with
  another `--user-data-dir` leaves its dump in the default profile's
  `Crash Reports` all the same; the fourth is
  `probe-launch-023435-345b6902.dmp` among the copies.)
  `liqin-study/scripts/minidump-peek.py` of the workspace reads such dumps
  without symbols; copies of the four are in
  `liqin-study/raw/vaenc-eval/default-driver-2026-11-28/crash-dumps/`.
- **Snap Chromium** (158) stays on the old driver. A snap cannot read host
  libraries: `diting-chromium-vaapi` copies `v4l2_drv_video.so` into
  `~/snap/chromium/common/dri` at login and writes `~/.chromium-browser.init`
  (VA-API feature flags) if there is none, so the snap never sees the `msm`
  name. After a package upgrade the copy is refreshed at the next login, or
  by running `diting-chromium-vaapi`. A Chromium profile is not readable
  by an older version, and the snap's was 158 against the deb's 156.
  **The snap is gone from the phone** (2026-11-28, at the owner's request,
  "delete it"): `snap save` first - snapshot 1, 82.9 MB, the profile of 158
  (`sudo snap forget 1` drops it for good, `snap restore 1` brings it
  back) - then `snap remove --purge chromium`; `diting-chromium-vaapi` is
  disabled on the phone (`systemctl --global disable`; a user-scope
  `disable` does not take, the unit is enabled for all users), so that it
  does not build `~/snap/chromium/common/dri` again at the next login.
  Of the 1.1 GB of snaps, the four content snaps that served only Chromium
  (`gnome-core26`, `gtk-common-themes`, `mesa-2404`, `mesa-2604`, about
  850 MB) are now used by nothing; `cups` is this phone's print service (no
  deb `cups-daemon` is installed) and stays. Every snap left on the phone
  is one the rootfs preseeds (`build-rootfs.sh`: snapd, bare, core24,
  core26, chromium, gnome-core26, gtk-common-themes, mesa-2404, mesa-2604
  and cups); the image still builds the snap.

Limits of `libva-v4l2-stateful`, which snap Chromium still uses:

- **The driver opens only `/dev/video0` or `/dev/video-dec0`**
  (`v4l2_open_device()` in upstream `src/v4l2-backend.c`). The iris decoder
  is `/dev/video0` only when it registers before the cameras, a race at every
  boot: on 2026-11-27 (the image of 40ae371, cameras first) it was
  `/dev/video4`, `vainfo` said `No V4L2 M2M decoder found`, and Chromium
  decoded in software although it had loaded the driver and could open the
  decoder's node from inside the snap. The package installs
  `/usr/lib/udev/rules.d/70-diting-iris-decoder.rules`, which symlinks
  `video-dec0` to the decoder whatever its number (`make verify` checks that
  it is in the image). With the rule in place `vainfo` lists the seven
  profiles again, and Chromium, restarted, held the decoder open while a
  video played.
- **Chromium path**: Chromium never calls `vaSyncSurface`, so the driver
  finishes each picture in `vaEndPicture`, and decodes straight into
  Chromium's buffers with only one CAPTURE buffer queued at a time (the
  firmware returns empty buffers for hidden VP9 frames out of order).
  Decoding is serialised per frame; 4K VP9 plays smoothly.
- **10-bit** (HEVC Main10, VP9 profile 2) is advertised but only NV12
  output is implemented: untested and expected to fail. `qcom-va-driver`
  does decode both, to P010 ("Video encoding", above).
- No AV1: the decoder lists only H.264, HEVC and VP9 (`VIDIOC_ENUM_FMT`).
- Kernel r38 or later is required: earlier iris read past its timestamp
  metadata (0084) and could end decoding with a spurious EOS.

### Screen sharing through the desktop portal crashes the portal backend: RustDesk cannot show this phone's screen (2026-11-27; cause found 2026-11-28, PARKED; on Plasma the session runs since 2026-11-30)

RustDesk 1.5.3 (`rustdesk-1.5.3-aarch64.deb` from the project's GitHub
release, sha256 `fa85e8d3…82ae19`) was installed on the phone at the owner's
request, to try the hardware encoder from a real client. It is the only
package that was added. Its unit `rustdesk.service` runs as root and starts
`--server` as the logged-in user; until 2026-11-28 a drop-in gave it
`LIBVA_DRIVER_NAME=qcom`, and since the default driver is `qcom-va-driver`
it needs nothing (the drop-in is removed, and its own check passes without
it). Left installed and enabled, with no permanent password and direct IP
access off. Scripts: `phone-rustdesk-install.sh` and
`phone-rustdesk-restore.sh` in `liuqin-study/scripts` of the workspace; logs
in `liuqin-study/raw/vaenc-eval/rustdesk-2026-11-27/`.

What the encoder side says (all on the phone):

- RustDesk's own check, `rustdesk --check-hwcodec-config`: "Encoder h264_vaapi
  created successfully", "test passed on attempt 1", and VAAPI decoders for
  H.264 and HEVC pass too; it keeps `ram_encode: [h264_vaapi]`. With the driver
  before patch 0004 it could not have opened the encoder.
- Every session negotiated H.264 ("connection count: 1, used preference: Auto,
  encoder: H264") with RustDesk 1.4.6 on the Mac, which decodes H.264 with
  VideoToolbox.

What stops it, in order. All of it is on the phone's desktop side; the kernel
log had nothing from the video core through all of it.

1. **The screen chooser segfaulted (2026-11-27) and was not seen again
   (2026-11-28).** `xdg-desktop-portal-wlr` (0.8.1-1) is the only backend
   here that offers ScreenCast (`wlr.portal`, `UseIn=…phosh…`), and it has no
   dialog of its own: it runs a chooser, the first being
   `slurp -f 'Monitor: %o' -or`. That evening `slurp` 1.6.0-1 mapped its
   overlay and segfaulted on the compositor's first keyboard events (exit
   139, at least four times: from the portal and run by hand, each time after
   RustDesk had opened its connection-manager window). The portal answered
   "User cancelled interaction" and RustDesk reported "Wayland portal
   handshake failed: wl-stage:select-sources:declined"; nothing was shown on
   the screen to confirm. After the reboot of 04:02 it did not reproduce: the
   archive's binary and a build of the same source, in portrait and in
   landscape, all wait for the click (under gdb
   `keyboard_handle_modifiers` is reached with a valid keymap). No patch was
   written: there is nothing to test one against.
2. **The portal backend crashes when a client takes the screen: the
   compositor gives it no buffer format.** phoc 0.54 (wlroots 0.19.2) has
   `ext-image-copy-capture-v1`, which the portal prefers ("wayland: using
   ext_image_copy_capture"). The capture source's constraints come from the
   output's swapchain
   (`wlr_ext_image_capture_source_v1_set_constraints_from_swapchain`), and on
   this machine they are empty. With the screen off, the usual state of a
   phone, the output is disabled: phoc logs `Swapchain for output 'DSI-1'
   failed test` at the moment the portal creates the session, and the source
   is left with nothing. With the screen on (woken through uinput, `enabled`
   read back from `/sys/class/drm`) no `shm_format` and no `dmabuf_format`
   arrives either; why was not traced further (that path asks the GLES2
   renderer, Mesa's msm driver, for a texture's read format and for its DRM
   fd). The portal (0.8.1, and master the same: `xdpw_ext_ic_session_init`
   does one roundtrip and does not look at what it got) answers Start with a
   node anyway. With a client that takes system memory the negotiation then
   yields nothing real: with RustDesk's `pipewiresrc` `format: 8, size: (1,
   1)`, with `gst-launch-1.0` `format: 0, size: (0, 0)`. `xdpw_buffer_create`
   finds none of it in its empty list and the portal dies two ways: "xdpw:
   unable to find format: 875713112" then "pipewire: failed to create xdpw
   buffer" and a segfault (0.8.1 destroys its own instance inside PipeWire's
   add-buffer callback and returns; what follows reads the buffer), or
   `Assertion 'format != DRM_FORMAT_INVALID' failed`. Seven crashes on
   2026-11-27, more on the 28th ("restart counter is at 7"). RustDesk is left
   with no source: its probe reads a 0x0 stream, 23 s later it starts again
   and the session manager links its stream to the first `Video/Source`, a
   camera (`pw.link: (76.0.0 -> 92.0.0) … Buffer allocation failed`), and the
   client gives up after 30 s ("Connection closed: Timeout"). No frame
   reached the encoder. **The old protocol works:** grim, which takes
   `zwlr_screencopy_v1`, captured the lock screen through wl_shm in
   XBGR8888, 1220x2712, in 340 ms (`grim-lockscreen-1220x2712.png`). The
   portal has that backend too, and picks the new one only because the
   compositor advertises it.
3. **`/dev/uinput` did not exist** (no module, not built in): the server
   logged "Failed to create keyboard/mouse: No such file or directory". With
   the fallback, xdo over XWayland, Wayland apps cannot be driven. **Fixed
   2026-11-28:** `CONFIG_INPUT_UINPUT=m` in `kernel/config/diting.config`;
   `uinput.ko` from that build in `/lib/modules/7.2.10-diting/updates/` on the
   phone, loaded with `modprobe uinput`. RustDesk's service then made its
   devices ("UInput keyboard device created successfully"; `RustDesk UInput
   Keyboard` and `mouce-library-fake-mouse` under
   `/sys/devices/virtual/input`), and a power key press from a test device
   woke the screen (`uinput-key.c`). It is not loaded at boot, as nothing
   asks for it (no udev rule for it on this image): after a reboot it takes
   `modprobe uinput`, until a `modules-load.d` entry is added.

The portal's log level is a command-line option, `-l TRACE`
(`XDPW_LOG_LEVEL` is not read): a drop-in with
`ExecStart=/usr/libexec/xdg-desktop-portal-wlr -l TRACE -c <config>` and a
config file holding `chooser_type = none` is the whole diagnosis. Both were
set for it and removed after. The trace of the crash is
`portal-wlr-trace-crash-display-off.txt` in
`liuqin-study/raw/vaenc-eval/rustdesk-2026-11-28/` of the workspace.

RustDesk's habits, for the next attempt:

- Direct IP access is off by default: nothing listens on 21118 until
  `rustdesk --option direct-server Y`, which also restarts the server.
- The first connection after the server has been idle for a minute is reset
  by `--service` ("restart server"); a client with a main window reconnects
  by itself. One started with `--connect` and no main window neither
  reconnects nor takes another `--connect`.
- `rustdesk --password` writes `RustDesk.toml`, not the options, and
  `--password ''` clears it.
- The unit's `ExecStop` is `pkill -f "rustdesk --"`: keep that string out of
  command lines that may be alive when the service stops. Drive the phone
  through scripts sent on stdin.
- The capture session is created 0.4 s after the connection: wake the screen
  before connecting, not after.
- A session on the client ends when its window is closed, and the phone logs
  "Connection closed: Reset by the peer". On 2026-11-28 the owner was at the
  Mac, and every window the test opened there was closed within a second.

What the test did to the phone, all undone:

- A portal request written by hand without `session_handle_token` aborts
  `xdg-desktop-portal` 1.21.1 (`xdp_session_initable_init`: `session->token
  != NULL`). The unit has no `Restart=`, so it stays down until
  `systemctl --user start xdg-desktop-portal`. It happened once, for 35 s.
- Reading the gadget's `UDC` attribute hangs in the kernel since the boot of
  21:12 (see "diting-hardware-recovery", below); one more `cat` was left in
  state D by a diagnostic that timed out on it.
- `apt-get purge wlr-randr` at the end of the diagnosis removed
  `budgie-desktop` and `budgie-desktop-environment` with it: `wlr-randr` was
  not installed for the diagnosis, it is Budgie's dependency. Both were put
  back in the versions dpkg had removed (10.10.2-1ubuntu4.1 and
  0.24.16ubuntu0.1), and `apt-get -s autoremove` is empty again. The
  conffiles of `budgie-desktop-environment` under `/etc` are the package's
  defaults again. `phone-screencast-restore.sh` carries the warning. The
  diagnosis's own packages were taken from apt's history, one by one.


**Parked on 2026-11-28:** the owner is replacing the GUI and the OS, so the
portal was not patched. **On Debian 13 with Plasma, 2026-11-30, the session
runs**: the entry "RustDesk runs a real session on Plasma now" in the Debian
section above and `docs/VIDEO_ENCODE.md` 12.10. The three things listed here
are all there (KDE's portal for a client that takes system memory, uinput,
and the screen on); what is still wrong is in that entry. What it would have
taken on the Phosh images, and what the next desktop
needs for RustDesk: a ScreenCast backend whose capture works for a client that
takes system memory (here: take the `zwlr_screencopy` backend when the ext
session comes back without a format, and do not destroy the instance inside
the add-buffer callback); uinput in the kernel; and the screen on, because
wlroots does not capture a disabled output and nothing in phosh turns it on
for a remote session. The hardware encoder itself has been tried from ffmpeg
and the driver's tests only. Scripts, in `liuqin-study/scripts` of the
workspace: `phone-screencast-probe.py` (asks the portal for the stream over
D-Bus and reads it with `gst-launch-1.0`; needs `gstreamer1.0-tools`),
`uinput-key.c` (built in the arm64 chroot), `phone-rustdesk-*.sh`,
`phone-screencast-restore.sh`. Two draft scripts for rebuilding `slurp` and
`xdg-desktop-portal-wlr` from the Ubuntu source with patches were never
finished and are not in the tree: `uncommitted/` under that raw directory.

### Reboot can hang after the video codec was used

Several reboots hung at the end of `systemd-shutdown` after iris sessions;
the owner had to hold the power key. Removing the iris module while the
core is initialised deadlocks (`iris_core_deinit` holds `core->lock` and
calls `disable_irq()`, while the IRQ thread waits for that lock); the
shutdown hang may be the same path. Not yet confirmed; the deadlock itself
is, see the next entry.

Since 0121 (driver-fix, 2026-11-26) the IRQs are drained before the
power-off and outside `core->lock`, which is this deadlock. The module was
not removed again to try it (`qcom_iris` is not unloaded and reloaded on
this phone, see below), and no shutdown has been watched for the hang
since.

### The iris error path deadlocks when the firmware watchdog fires (2026-11-26; the IRQ wait fixed by 0121, read again that evening)

Reproduced on the decode path, on formal-7.2.10-52 with the r54 DTB. Twelve
VA-API decoders were started at once on the one iris decoder (to read which
OPP the core runs at; one at a time is what the tests before it used, and
nothing in between was tried). The firmware's CPU watchdog fired
(`received watchdog interrupt`, `cpu watchdog error received`, `system
error of type 0x5000001`); the sessions started after it got `system error
of type 0x5000003`, then `core init failed`, a WARNING in
`vb2_start_streaming`, and `Unbalanced enable for IRQ 218` from `iris_open()`
→ `iris_core_init()` → `iris_vpu_power_on()`.

From then on three parties wait for each other and nothing but a reboot ends
it (kernel stacks of that boot, uptime 27661 s):

- `kworker/0:0+events` runs `iris_sys_error_handler()`:
  `iris_core_deinit()` → `iris_vpu_power_off()` → `disable_irq()` →
  `__synchronize_irq()`, holding `core->lock`;
- `irq/218-iris` sits in `iris_hfi_isr_handler()`, waiting for `core->lock`;
- every process that then closes a session (`VIDIOC_STREAMOFF` →
  `iris_session_streamoff()` → `iris_hfi_gen2_session_stop()` →
  `iris_hfi_queue_cmd_write()`, in the runtime PM resume of the device) goes
  to D state and stays there; eight `ffmpeg` were left like that, `SIGKILL`
  included.

Hardware decoding is gone for that boot; the rest of the system was not
affected (USB, SSH, display). This is the deadlock the entry above suspects
for the shutdown hang, on a path decode alone reaches. The fix belongs in
`iris_core_deinit()` and the ISR: not disabling the IRQ under `core->lock`,
and failing opens and session stops with an error once the core is in the
error state, instead of resuming the device. Until then, few decode sessions
at a time, and a reboot when `dmesg` shows the watchdog lines.

**Read again on 2026-11-26 in the evening**, on driver-fix with 0119–0129
(0121 is the fix this entry asks for; 0119, 0120 and 0123 change the
power-off around it): twelve VA-API decoders at once again, this time on a
4K clip. The firmware did not reach its watchdog. The driver let eight
sessions through (the frame limit of 0123), refused four
(`current session not supported(-12)`; ffmpeg decoded those four in
software), and the firmware answered the eight with `system error of type
0x5000003` - `HFI_SYS_ERROR_FATAL` in the vendor's `hfi_property.h`. No
`core init failed`, no `Unbalanced enable`, no process in D state: the
system-error worker ran to the end and the core went back to suspended.
Decoding (VA-API and ffmpeg's `hevc_v4l2m2m`, both equal to a software
decode) and encoding worked in the same boot afterwards. What this shows is
that a firmware system error no longer locks the driver. It does not show
that the watchdog path is fixed: that path was not reached again, and the
clip of the morning is not on record, so the two runs are not the same
load.

What the overload still leaves. None of it is reached with a few sessions
at a time:

- A WARNING at `videobuf2-core.c:1821` in `vb2_start_streaming`: on a failed
  start the driver hands the queued buffers back as `STATE_ERROR`, where vb2
  asks for `STATE_QUEUED`. The same line in the morning's run; upstream
  reads the same in 7.3.4.
- One SMMU context fault from the video core (`SID=0x2184`,
  `iova=0x07e00000`, a translation fault) while the sessions failed: an
  address that was not mapped at that moment. None in the 1085 s before,
  none after.
- Two of the eight ffmpeg processes spun in user space after the decoder
  error (one frame thread at 100 % CPU) and ignored SIGTERM; SIGKILL ends
  them. Nothing stays in the kernel.
- The driver's limit (eight 4K sessions) is above what the firmware serves
  at that load. `iris_check_core_mbps()` exists for the load and is not
  called by the admission check.

The first and the last of these are gone since (0133, 0134), and the
recovery path had a hole that this load showed: the next entry.

### Sessions the firmware serves, and the hole the recovery had: 0130–0135 (2026-11-26)

On the phone since 2026-11-26 23:05 as the module alone
(`updates/qcom-iris.ko`, `13c30150b3afe8f5…`): the kernel image, its
configuration and the DTB are those of 0119–0129, byte for byte. What
changed, with what was read before and after:

- **Admission by frame size (0134).** The driver's limit was the vendor's
  MAX_MBPF (276480 macroblocks a frame: eight sessions of 4K), and
  decoders start with a frame rate the load check cannot see, so every
  session was admitted. Read with VA-API decoders on the kernel before:
  four sessions of 4K decode to their end; the fifth, and more, ended in
  the firmware's fatal system error in nine of nine runs, whatever the
  pacing, the spacing or the stream (intra-only, P-frames); of the mixes
  just above the figure, one of four passed. The limit is now what passed,
  130560 macroblocks a frame. Read since, three times: the fifth decoder
  of 4K is refused at once (`current session not supported(-12)`; ffmpeg
  decodes that one in software) and the four others are not disturbed.
- **The session count at open() (0130, upstream `397ebadcbc`; 0131,
  local, frees the controls of the instance that is refused).** Sixteen
  sessions, as the firmware has: the 17th `open()` fails with `EBUSY`, in
  0 ms. One process opening `/dev/video0` twenty times gets sixteen;
  after an overload the node opens again the same way.
- **The queues of an instance in error (0133, local).** The two videobuf2
  warnings above are gone: a buffer that arrives at an instance in the
  error state comes back as queued, as `start_streaming()` hands back the
  rest, and the session takes a buffer before it puts it on the ready
  queue. The queues are not marked in error on purpose (see the reset
  below): a process with buffers queued learns of the error when it
  closes the session. Read: fifteen 1080p decoders at once, when they end
  in the firmware's error, are all gone in 2–6 s without a signal, no D
  state, no warning line, and the next decode is correct.
- **0132 (upstream `4524809316`)** cancels the system-error work when the
  driver is removed. Not exercised: the module is not removed on this
  phone.
- **The hole in the recovery (0135, local).** `iris_core_init()` returns
  `-EINVAL` when the core is in `IRIS_CORE_ERROR`, and went on to the
  label that writes `IRIS_CORE_DEINIT` - over a core that is still
  powered on, with its IRQ enabled and its firmware loaded. The worker
  that recovers the core starts with `iris_core_deinit()`, which powers
  off unless the state is `IRIS_CORE_DEINIT`. So one `open()` in the
  window between the firmware's error and that worker (10 ms and more)
  made it skip the power-off, and the `iris_core_init()` that followed
  powered on a core that was on. Upstream has it to this day (7.2.10 and
  master of 2026-11-16 read the same). Now the state is left as it is:
  the `open()` gets its `-EINVAL` and the worker powers the core off
  first. Where nothing had scheduled the worker (the firmware answering
  the system init with an error, or not within a second), the refused
  `open()` schedules it.

**The reset, and what it was.** A first build of this batch marked the
queues of an instance in error as well (`vb2_queue_error()` from
`iris_inst_change_state()`). With it, seventeen 1080p decoders started
half a second apart followed by twenty opens **reset the SoC twice**
(21:33, and the replay with the kernel log captured live). The log of the
replay, against the code: the firmware's system error at 422.30 s; the
recovery; a second system error 105 ms after the first; 8 ms later the
`core init failed` of an `open()` - refused, and on that path the state
written to `IRIS_CORE_DEINIT` while the core was on; the next run of the
worker, 9.6 ms after that line, `Unbalanced enable for IRQ 219` from
`iris_vpu_power_on()`: the power-off's `disable_irq()` had not run. The
firmware watchdog fired 2.2 s later, and the twenty opens that followed
reset the SoC. The `Unbalanced enable for IRQ 218` from `iris_open()`
read the same morning fits the same path. The marking itself did no
harm: it only made an `open()` in that window more likely. The phone was
put back on the module of 0119–0129 in between, then on this batch
without the marking (22:04), which has the hole as well: the same
sequence then ran three times without reaching the window, as it had
twice with the marking. With 0135 the window was forced: an
`open()` and `close()` every 2 ms on the decoder node around the same
overload, three rounds, 27 to 29 thousand opens each; 53 to 75 per round
fell in the window and were refused (196 `core init failed` in the log),
and there was no `Unbalanced enable`, no watchdog and no reset; the
decode after each round was correct.

What the overload still leaves, with 0130–0135:

- Fifteen to seventeen sessions of 1080p are above what the firmware
  serves at times, and a limit on the frame size cannot tell them apart:
  sixteen started together failed twice of twice, fifteen failed in three
  of four runs, seventeen started half a second apart failed in three of
  six, while thirteen, fourteen and sixteen started a second apart
  passed. They end in the firmware's error (`0x5000003`), each time with
  one SMMU context fault from the video core (`SID=0x2184`), and while
  the sessions still submit, the driver recovers about once a second (up
  to eleven `received system error` lines in four seconds), until they
  are gone. Nothing stays in the kernel.

### The video decoder on a cold start: frames differ, and a reset after a reload by hand (2026-11-26, ON HOLD)

**On hold by the owner's decision**: video decoding stays as it is until the
other drivers are in order. Nothing below is being worked on, and two things
are not to be done on the phone meanwhile: decode experiments, and unloading
`qcom_iris` to load it again.

Read on driver-fix batch 1 (patches 0001–0115), the kernel the phone runs
since 2026-11-26. The driver, its firmware and the device tree are what the
phone ran before; the nine new patches touch none of them.

- **The first decodes of a boot are not bit-exact.** Through ffmpeg with
  VA-API (`libva-v4l2-stateful`), against a software decode of the same
  clip: the first clip after boot (x264 medium, 60 frames) differed in all
  60 frames, the second (x264 veryfast, 60 frames) in 50. A few minutes
  later, with the decoder in use in between, the same two clips gave 60 of 60
  and 150 of 150 identical frames, and the comparison of
  `docs/liuqin-study/VIDEO_DECODE.md` (GStreamer V4L2 against software) gave
  the result recorded there: H.264 and HEVC 8- and 10-bit 90 of 90, VP9 as
  before. So the hardware is right once warm; what the first sessions after
  boot do was not looked at. Whether the old kernel did the same was never
  read: the tests of 2026-11-25 all ran hours after boot.
- **A reload by hand reset the phone.** To reach a cold decoder without a
  reboot, `qcom_iris` was unloaded and loaded again (`modprobe -r qcom_iris`,
  `modprobe qcom_iris`, no user of `/dev/video0` at the time) and a decode
  was started at once. The connection dropped in that moment. The journal of
  that boot ends with nothing after the `sudo` line that started the test:
  no shutdown, no kernel message; `/sys/fs/pstore` is empty; the phone came
  back with the same boot reason fields as after a normal reboot
  (`bootinfo.pureason=0x80001 bootinfo.pdreason=0x2`) and with the same
  kernel and modules. Whether an unload and reload of `qcom_iris` is
  supported at all — firmware, reserved memory, the protection domains —
  was not checked.

What it costs: nothing in normal use so far. Two complete boots with this
kernel, no process in D state, no decoder error in either log. The sample
clips, all under `/var/tmp`, were removed. pstore gave nothing on this reset:
after such an end, do not count on a console log.

### Boot: ten SMMU context faults in the log, at least 3,232 in all (2026-11-26)

Each of the last sixteen boots in the journal logs ten `Unhandled context
fault` lines from the display controller (`mdss`: `SID=0x2800` and `0x2c00`
are one stream, its mask is `0x402`; `cb=9`; IOVAs from `0xb8000980` up) in
the first seconds, known as "the ten at boot". They are the first ten: the
line is limited to ten per 5 s, and when the next fault of that SMMU
arrived, 1083 s later in the boot of 2026-11-26 18:18, the kernel reported
`arm_smmu_context_fault: 3222 callbacks suppressed` - that many more were
dropped in the same burst. The display driver probing while the bootloader's
splash is still being scanned out is the likely reason; not looked at.
Harmless so far, and the same on every boot of this kernel line.

### One boot with `qcom-battmgr-usb` not answering `voltage_now` once (2026-11-26 18:18; seen once)

`power_supply qcom-battmgr-usb: driver failed to report 'voltage_now'
property: -110` at 11.68 s of the boot of driver-fix batch 4, between the
`hexagonrpcd` lines that say the ADSP's `sns_registry` is not there yet.
None of the seven boots before it has the line, and that batch does not
touch the battery code (`qcom_battmgr.ko` is the one of batch 1). The
property read 5.23 V an hour later. Most likely a read that reached the
driver before the ADSP's battery manager answered. Seen once: watched, not
chased.

### One boot with the greeter's user manager stopping past its timeout (2026-11-26 22:04; seen once as failed)

`user@100.service`, the user manager of greetd's greeter (`_greetd`),
failed with `Result: timeout` 44 s into the boot: its stop was held by
`obex.service` ("User job obex.service/stop running"), and systemd killed
the manager. The desktop session was not affected; `systemctl
is-system-running` said `degraded` until the next boot. In the two boots
before, the same manager logged `xdg-document-portal.service: Failed to
kill control group` and stopped all the same. The video driver is not in
it: the boot after, on the module with 0135, came up `running`. Watched.

### Memory: 1.6 GiB of the 12 GB is reserved before Linux counts (2026-11-26; 628 MiB of it optional)

`MemTotal` is 10,614,296 kB on the 12 GB phone. 12,301,312 kB reach the
kernel (about 275 MiB are held before that), and 1.63 GiB is reserved at
boot: the device tree's reserved-memory, about 1.36 GiB (the modem 306
MiB, other firmware about 250 MiB, two regions for virtual machines about
155 MiB, `splash_mem` 43 MiB, and three that upstream's `sm8450.dtsi` has
and the stock device trees of this phone do not: `mte_mem` 512 MiB,
`trusted_apps_mem` 57 MiB, `trusted_apps_ext_mem` 59 MiB - 628 MiB), CMA
44 MiB, swiotlb 64 MiB, the kernel about 170 MiB. Upstream removed the
three in 7.3.x ("not present on downstream device trees and only take
memory away from the AP"). `kernel/patches-experimental/0136-…` does the
same on 7.2.10; `release/driver-fix-batch5/optional-0136-reserved-memory/`
has a `vendor_boot.img` with it, built and **not flashed**: it is a write
to `vendor_boot_a`, so it waits for the owner.

### Char-device use-after-free at boot (oops in `kobj_lookup`)

Seen twice on r35/r36: `v4l_id` (udev) oopses in `chrdev_open` ->
`kobj_lookup` at virtual address `0x2400000000`/`0x2400000008`, i.e. a
stale entry in the char-device map from a driver that freed its cdev
without unregistering it. With `kernel.panic=0` the boot hangs. Driver not
identified yet. A KASAN build (generic, inline) boots too slowly for the
default `deferred_probe_timeout`: GPU SMMU and CCI probes time out and
the boot hangs in PCIe probing at ~20 s, so the KASAN run needs a longer
timeout. That KASAN run did find a global out-of-bounds read in
`qcom_spmi_temp_alarm` (fixed by patch 0082).

### Compute DSP (CDSP) and FastRPC

The CDSP runs since r46 (0094, firmware 0.9.5 with `cdsp.mbn` and the
vendor's `dsp/cdsp` libraries, including `fastrpc_shell_unsigned_3`).
libcdsprpc finds the process shells through
`/usr/share/qcom/conf.d/xiaomi-diting.yaml` (device package 0.7.17), and the
logged-in user can open `/dev/fastrpc-cdsp` (udev `uaccess`).
DEVICE-TESTED 2026-10-21: Qualcomm's `fastrpc_test -d 3 -U 1 -a v68`
(calculator, multithreading, HAP memory) passes in an unsigned PD, 3 of 3
runs. Limits:

- **No dma-buf heap**: when libcdsprpc can open `/dev/dma_heap/system` it
  allocates its shared buffers there; those are CPU-cached and the fastrpc
  driver does no cache maintenance on them, so the DSP reads stale data and
  dynamic loading fails at random ("bad elf magic", "mmap hdrs failed",
  "lseek failed"). Users without access to the heap (the default; only root
  and the `fastrpc` group have it) get the driver's own buffers and work.
  Do not add users to the `fastrpc` group; run root clients with
  `InaccessiblePaths=/dev/dma_heap` like `diting-audiopd.service`.
- Only unsigned PDs: signed PDs would need Xiaomi's test signatures.
- Machine learning on the HTP (Qualcomm AI Engine Direct / QNN, Hexagon
  v69) not yet tried.

### Rare early-boot oops while fastrpc probes (seen once)

One boot oopsed at 6.8 s (`paging request at 0000002400000000`) while the
CDSP fastrpc context banks were probing; the call trace was lost. With
`kernel.panic=0` the phone then hangs; `/etc/sysctl.d/90-diting-panic.conf`
on the test phone now sets 10 s (applies only after systemd-sysctl).

## Fixed, kept here for context

- **The video encoder (0119–0129, 2026-11-26).** With the encoder enabled
  in r35, starting its raw input port hung the firmware and the next
  command reset the SoC, so r36 registered the decoder only. On Iris2 the
  encoder's ARP buffers belong in the secure non-pixel DMA context (SID
  `0x2184`, VMID 11 = `CP_NON_PIXEL`), with that context's page tables
  shared with the VMID through `qcom_scm_assign_mem`; the core also needs
  the vendor's reset and power-down sequence. liuqin-linux-kit had both on
  the same SoC. The eleven patches take its six and three upstream fixes
  (7.2.10 lacks them; 7.3.4 is not needed, the phone's firmware and device
  tree already have the secure context). `docs/liuqin-study/KERNEL_COMMITS.md`
  §8 lists them; the limits that remain are in "Video encoding" above.
- **A configuration change and the modules on the phone (2026-11-26).** The
  phone keeps the modules of its package; they fit a new kernel only while
  the configuration stays. With the filesystems switched on, two things went
  wrong in one boot. `btrfs.ko` of the package, compiled before fscrypt and
  fs-verity changed the layout of `struct inode`, oopsed in `open_ctree()`
  when a test mounted a btrfs image; the superblock it left behind held its
  lock, every later `sync()` waited forever, the phone got sluggish and the
  reboot had to be `sync -f /` and SysRq-b. Then Wi-Fi did not come up:
  `libarc4` had become built in, its file stayed, and `modprobe mac80211`
  stopped at the dependency `libarc4.ko` ("exports duplicate symbol").
  Since then btrfs, overlay, ubifs, cuse and NVMe are built in too, the files
  of the 19 modules that became built in were moved away, and the lists of
  the running build (`modules.builtin`) are on the phone. The procedure is in
  `ci/KERNEL.md` ("When the configuration changes").
- **ADSP services late or missing after boot** (device package 0.7.14):
  udev loaded `qcom_pd_mapper` in parallel with `qcom_q6v5_pas`; when the
  ADSP (started first, ~7 s) found no PD mapper it retried only after 50 s,
  300 s or not at all. Until then the battery read 0 % (`-EAGAIN`), charging
  was not reported, speaker protection failed and there was no sound card.
  `/etc/modprobe.d/diting-dsp.conf` now loads the PD mapper first: ADSP
  services at ~13 s, sound card and speaker protection at ~15 s.
- **GPU GMU resume** (0027): the A730v3 GMU needs up to 12 ms to leave reset;
  upstream waited 10 ms. Now 100 ms like downstream.
- **A/B retry counter**: `diting-boot-successful.service` marks the slot
  successful, else ABL marks it unbootable after 7 boots.
- **Mobile data** (0030–0043, firmware 0.6.0): IPA v5.1 from the XEC kernel.
  The ModemManager TUN placeholder port of device package 0.4.x is gone.

- **Waydroid** (2026-10-15): Android had no internet (kernel lacked policy
  routing; fixed in r44) and no shared storage (the MAINLINE vendor image
  declares an OMX codec service it does not ship, so MediaProvider hangs).
  Steps for users: `docs/WAYDROID.md`.

## Configuration the owner sets per phone (not packaged)

Cellular Settings (`packages/cellular-settings`, 2026-11-27) does all of
this on the phone: its Mobile data page makes the connection, its Network
page sets the mode and the preference, and "Keep for next boot" writes the
file, without a password from the desktop session. What it does underneath
is this:

- Mobile data APN: a NetworkManager `gsm` connection, e.g.
  `nmcli c add type gsm ifname '*' con-name mobile gsm.apn <apn>`. Odido uses
  `smartsites.t-mobile`. Wi-Fi keeps the lower route metric. Give the
  connection `connection.autoconnect-retries 1` as well: NetworkManager
  starts the next activation 2 ms after a failed one (2026-11-24, below).
- Network mode: `/etc/diting/modem-mode`, e.g. `allowed="3g|4g|5g"` and
  `preferred="5g"`, is set on every boot (`diting-modem-setup` and
  `diting-modem-mode.service`). The desktop's mobile network settings do not
  survive a boot; without the file every technology is allowed (2026-11-24,
  below).
- Same file, for an LTE-only carrier such as China Telecom:
  `usage="data"` and `service_domain="ps-only"` (`diting-nas-pref` at boot;
  2026-11-25, below). Leave them out where 2G/3G calls and SMS must work.
- **None of this survives a rootfs installed again**, and the loss of the
  file cost an evening of drops on 2026-11-26 (last section): after a
  reinstall set it all again, Cellular Settings first.
- rmtfs runs read-only (`-r`): modem EFS changes do not persist, which is why
  `diting-modem-setup` re-applies the USIM session and RAT preference each boot.

## Public images

- Tested on one unit only (EEA, HyperOS OS3.0.5.0.VLFEUXM). Other
  HyperOS/MIUI versions give other firmware builds (ADSP, modem, ACDB); the
  audio topology and the IPA data were only checked against this one.
- The vendor partition carries a second main camera (Samsung HM6); units
  with it have no main camera.
- Bluetooth address: the QCA6490 reports the placeholder of the generic
  NVM (`00:00:00:00:5A:AD`) and the kernel starts it unconfigured unless
  it is given one. `diting-bt-address` derives a locally administered
  address from the factory Wi-Fi address in persist (the same after every
  reflash; the hashed machine id where there is none). Boot images built
  on the phone carry it in the device tree (`diting-bt-fixup` writes them
  on the first boot); server-built ones do not, and `diting-bt-setup`
  then sets it at runtime on every boot. For an address of your own:
  `/etc/diting/bt-address`. (Upstream's EEA unit was reported to run with
  the placeholder instead of starting unconfigured; not seen here, and
  `diting-bt-setup` leaves such a controller alone.)
- The default PIN 147147 is public; users must change it (`passwd`). sudo
  asks for it (owner images: no password, key-only SSH).
- The full image has not been flashed on a phone by the owner; its parts
  (kernel, packages, firmware extraction) were tested separately.

## Risks / not verified

- eUSB2 repeater: upstream `nxp,ptn3222` driver does not apply the vendor tuning
  values.
- UFS limited to the SM8450 300 MHz clock table (vendor: 850 MHz); performance only.
- Regulator supply parents (`vdd-*-supply`) are not described. PM8350B L1 and
  PMR735B regulators not described.
- `fw_devlink.sync_state=timeout` is on the cmdline because gcc/gpucc wait for
  the GMU forever otherwise.
- GPU identity: the A730v3 (chip id 0x07030002) runs with the upstream A730
  (0x07030001) catalog entry, which Mesa knows as FD730.
- IPA: the XEC v5.1 data was written for SM8450 (OnePlus 10 Pro); SM8475 values
  were only cross-checked against the vendor DT, not against vendor `ipa3`
  resource tables. Throughput, tethering and IPv6 untested.
- Build host: GCC crashes with THP on the edge host kernel; worked around with
  `nothp` (BUILD.md).
- CoreSight/QDSS nodes inherited from `sm8450.dtsi` stay blacklisted
  (`/etc/modprobe.d/diting-bringup.conf`).

## CN units: display pipeline wedges on the idle dim (2026-11-21)

On a CN unit (OS3.0.3.0.VLFCNXM firmware) every idle dim froze the UI and
blacked the screen: the DSI brightness write (DCS 0x51) times out
(`dsi_cmds2buf_tx: cmd dma tx failed`), after which DPU commits never
finish (`wait for commit done returned -22/-110`, `ctl start interrupt
wait failed`, ~450 errors per wedge) and the panel does not come back
until reboot. The EEA unit of the original author does not show this.
Workaround (shipped as a note, not packaged): disable idle blanking —

    gsettings set org.gnome.desktop.session idle-delay 0
    gsettings set org.gnome.desktop.screensaver idle-activation-enabled false

A proper fix needs panel/driver work on the dim path (patch 0015 territory).

## The PMK8350 RTC: the AP cannot write it, and reading it at boot put the clock in 1970 (2026-11-21; the second half found and fixed 2026-11-26; the third, NTP without an answer, 2026-11-27)

The SPMI PMIC arbiter rejects every AP write to the RTC registers
("disallowed SPMI write to sid=0, addr=0x61xx"): allow-set-time makes
rtc_set_time reachable, and the kernel's NTP sync_hw_clock worker then
retries the rejected write ~47 times per second, forever (12k+ denied
writes per boot). The RTC is read-only for the AP - the Rubik Pi 3
precedent does not transfer. Keep the RTC read-only (patch 0028 as
upstream); time persistence is systemd's timesync clock file plus NTP
after any unclean poweroff.

The other half, found on 2026-11-26: reading it is as wrong as writing it.
The RTC counts from 1970-01-01 at every PMIC reset. Its driver is a module
(`rtc-pm8xxx.ko`, loaded at 5 s), and `drivers/rtc/class.c` sets the system
clock from the device named in `CONFIG_RTC_HCTOSYS_DEVICE` when that device
registers, whatever the clock is. So systemd restored
`/var/lib/systemd/timesync/clock` at 4 s, and at 5.38 s the clock went back
to 1970 and stayed there until the first NTP reply — 245 s after boot in
the boot of 08:29 that day. In that window certificates fail, new files get
1970 timestamps, and the journal is out of order.

`kernel/config/diting.config` now has `# CONFIG_RTC_HCTOSYS is not set`
(driver-fix). DEVICE-TESTED 2026-11-26 09:03: the journal of the boot after
the change has systemd's "System time advanced" line at 3.4 s, no
"setting system clock" line, and no entry stamped before 2026; the clock
was 9 s behind until NTP, instead of 56 years. The RTC is still registered
as rtc0, so wake alarms are as before.

The third leg, found on 2026-11-27: NTP had no answer. The phone's clock
was 26 minutes behind, and "Automatic Date & Time" in the settings made no
difference, because it only starts and stops `systemd-timesyncd`, which
was running: in the boot since the reinstall of 2026-11-26 it had timed
out 91 times and never had a reply. Every request to the four addresses of
`ntp.ubuntu.com` went unanswered, on the Wi-Fi the phone was on; the
cellular path was not measured. A request of our own was answered by
`ntp.aliyun.com` in 60 ms and by `cn.pool.ntp.org` in 11 ms, both with the
same offset, +1580.9 s. The other servers tried were silent too
(`pool.ntp.org`, `time.cloudflare.com`, and `ntp.tencent.com`). In the
morning of 2026-11-26 Ubuntu's servers had still answered (245 s after
boot, above), so it is the network and the hour. Without a reply the clock
is what the clock file of the image said at the first boot, and nothing
corrects it.

Device 0.7.37 installs `/usr/lib/systemd/timesyncd.conf.d/10-diting-timesyncd.conf`:
`NTP=ntp.ubuntu.com ntp.aliyun.com cn.pool.ntp.org`. systemd-timesyncd
tries the servers in turn, so where Ubuntu's answer nothing changes, and
where they do not it reaches one that does after their four timeouts.
DEVICE-TESTED 2026-11-27: on the phone, with that file and nothing under
`/etc/systemd/timesyncd.conf.d/`, four timeouts of 10 s, then "Contacted
time server 203.107.6.88 (ntp.aliyun.com)", the clock stepped forward by
26 min 20 s, equal to the Mac's to the second, `NTPSynchronized=yes`. The
file was copied there by hand from the 0.7.37 deb: dpkg on the phone still
says 0.7.36, as a deb upgrade runs `update-initramfs` and the hook that
writes the boot images. The deb was built in the builder image on the
build host; the kernel image has no `alsatplg`, so `make packages` does
not run in its container.

## CN units: no audio - the ADSP's SPF never answers (2026-11-21, RESOLVED 2026-11-22)

> **Resolved 2026-11-22:** the SPF never initialized because the DT's
> `qcom,vmids = <LPASS ADSP_HEAP>` on the fastrpc node made the kernel
> `qcom_scm_assign_mem()` the audio PD's 12 MiB remote-heap pool away
> from HLOS; subsequent coherent allocations from that pool aborted in
> `dcache_clean_poc()` (synchronous external abort, seen in dmesg with
> PID adsprpcd) and the audio PD's heap stayed half-broken. Removing
> `qcom,vmids` (patch 0045) fixed it; also required: `alsa-ucm-conf`
> installed (UCM2 resolution) and the UCM EnableSequence switches.
> Speaker playback verified. Full story: AUDIO-SPF.md, "RESOLUTION".

On the CN unit (OS3.3.3.0.VLFCNXM-extracted firmware) there is no sound at
all: every playback open fails and WirePlumber only creates a dummy sink.

    qcom-apm gprsvc:service:2:1: CMD timeout for [1001021] opcode

0x01001021 is APM_CMD_GET_SPF_STATE: at boot (13 s, before any audio
service) the q6apm driver's probe handshake with the ADSP's audio
framework times out, and a manual re-bind of the APM device first logs
"GPR: Port(1) is not registered" - the CN ADSP firmware's SPF never
registers its GPR port with the kernel. Every graph operation then fails
(FE opens return EINVAL, the ALSA card exposes no profiles).

Excluded with evidence: the CN voice topology (same timeout with the
plain device-package topology), missing components (cs35l41 x2 with DSP
firmware, wcd938x, all four lpass macros probe), the 1972 boot clock
(same timeout after a time-correct ADSP restart), the persist speaker
calibration (present on the real unit, protection DSP runs with
calibrated R), failed services (none) and userspace holders (none).

Next steps when picking this up:
- Establish whether audio ever worked on any CN boot (bisects a kernel
  regression against a firmware difference; the r46->r50 patches are
  log-level only and the config sweep touches nothing audio-related).
- Decisive test: extract the EEA firmware_mnt's adsp image from an EEA
  fastboot ROM and run it with the CN extraction for everything else.

## UFS controller wedges after SoC-level crash loops (2026-11-23, RESOLVED same day)

After a day of iris-encoder experiments killed the SoC repeatedly
(watchdog resets), the phone stopped booting to a usable system: the
kernel and initramfs came up, but the rootfs never mounted — black
screen, no USB network.

Symptoms (visible only through the `diting.debug=usb` initramfs shell):

- `ufshcd_check_errors: saved_err 0x4 saved_uic_err 0x4` error storm,
  SCSI commands fail with hostbyte=0x07, err handler loops forever.
- Raw single-sector reads at the start of sda37 succeed; reads further
  into the partition HANG. `mount` fails with I/O error.
- Driver-level `unbind`/`bind` of ufshcd-qcom restores short reads
  briefly — not a fix.

Root cause: UFS controller/link state machine left wedged by the crash
loop. Every reboot of the day (fastboot, watchdog, `reboot -f`) is a
WARM reset — the UFS power domain never drops, so the wedge survives
all of them.

The fix — a true power cycle:

1. Boot the debug image (`DITING_ROOT_CMDLINE="diting.debug=usb"`),
   wait for the `cu.usbmodem*` serial node on the Mac.
2. If the shell is stuck, force-reset (long-press power) and retry.
3. Send `poweroff -f` over the serial shell (skip sync — the point is
   to cut power, not to touch the broken storage).
4. Wait 30 s+, power on cold.

After the cold boot: zero ufshcd errors, rootfs mounts, system is
normal. No reflash was needed; the filesystem survived.

Discipline for future encoder experiments: every fw-crash session has
a nonzero chance of wedging UFS this way. End such a session with a
deliberate `poweroff` + cold boot before trusting the phone again. If
a full reflash is ever wanted anyway, a complete r51 owner set is kept
at `release/r51-images/` on the Mac (boot, vendor_boot, sparse rootfs).

## Kernels after r51 black-screened at boot: initramfs lost e2fsck (2026-11-23, RESOLVED)

Every -52-era boot image hung before the rootfs came up (PID 1 stuck in
do_wait inside the initramfs, black screen, no SSH), while the r51 images
booted reliably. The kernel and DT were exonerated by diffing the
decompiled DTBs (only camera nodes differ). The real difference was the
RAMDISK: builds after r51 had lost /usr/sbin/e2fsck, fsck and logsave.

Mechanism: the root fstab entry is `LABEL=diting-root` (fsck pass 1),
and the initramfs-tools fsck hook resolves that device on the BUILD
SERVER to identify the filesystem type. When a diting-root labelled
image happens to be attached during the build, the hook works; without
one (the normal case since Nov 22) it silently skips, the initramfs
ships without fsck binaries, and the boot waits forever at the root
fsck step. A build-environment flake that looked like a kernel
regression.

Fix (deterministic): `FSTYPE=ext4` in the device package's
initramfs-tools conf.d, so the hook never needs to resolve the device.
The hot-fixed work/rootfs and the committed package source both carry
it; any fresh `make rootfs` picks it up automatically.

Rescue tooling for a hung boot: `diting.debug=usb` on the cmdline gives
a root shell on the USB ACM serial (see scripts/serial-fsck.py —
e2fsck over serial; the same channel also carries module/file pushes
and poweroff for cold reboots).

## ModemManager segfaulted on every failed dial: the phone ran a build without the netlink fix (2026-11-24, RESOLVED same day)

For as long as the network did not accept dials, ModemManager died with
SIGSEGV every few minutes: 12 times in 75 minutes that evening. systemd
restarted it each time (about 30 s without a modem, then the next dial),
so it showed as "mobile data dies intermittently" and kept the redial
watchdog busy.

Four cores (systemd-coredump) show the same crash: PC 0x30, the return
address in `netlink_messages_cb`, and below it `netlink_setlink_ready`.
That is the netlink use-after-free of upstream 9317cbc4, which
`packages/modemmanager/0001` fixes: the completion handler called the
function pointer it read from the transaction it had just freed. It does
not need a suspend. When dials fail in quick succession (next section)
the netlink transactions of the `qmapmux0.0` link follow each other fast
enough for the freed memory to be reused; the old binary crashed within
five such links.

The phone did not have that fix. Its package said
`1.25.95-1ubuntu1diting2` and `dpkg -V` was clean, but it came from
`/tmp/mm2.deb` (installed 2026-11-22 07:40 going by the apt log), two
minutes before the build with both patches was written on the build
host. The disassembly of the call site tells the two apart: that binary
loads the pointer from the freed object, the build of this repository
loads it into a register before the free. It had 0002, the quick suspend
hooks, and not 0001.

Fix: `modemmanager` and `libmm-glib0` reinstalled from `output/debs/` on
the build host. The build is reproducible: the rebuild has the build-ids
of the November 22 packages. In its first 83 minutes the rebuilt binary
went through 72 dials and 17 link creations without a crash. The check
for any phone is in `packages/modemmanager/README.md`; the package
version cannot show it. Every ModemManager observation on this phone
between those two dates was made without the fix, whatever the version
said.

## NetworkManager dialled twelve times in a second after a failed connect (2026-11-24, MITIGATED)

With debug logging on NetworkManager, one activation is up to three
dials: `modem-broadband` tries ip type `ipv4v6`, then `ipv4`, then `ipv6`.
When all three fail, the device goes to failed and the policy
auto-activates the same connection again 2 ms later (the errors, `cm
error: unknown` and `pdn-ipv4-call-throttled`, are "unmapped": the
failure reason is unknown, so nothing holds the connection back). With
the default of four tries that is 12 dials in under a second, each
creating and deleting a `qmapmux0.0` link and asking the network for a
PDN connection. Every failed dial thus became twelve, which prolongs the
modem's PDN throttle, and it gave the use-after-free above its window.

Mitigation on the owner's phone: `connection.autoconnect-retries 1` on
the gsm connection. Before, a failed autoconnect was followed by the
next one within 5 ms; after, the same failure (registration timeout) was
not followed by another autoconnect, and the next dial came from
`diting-modem-redial`, which has the 15-minute back-off. The three ip
types and the missing back-off are NetworkManager's; not changed here.

## The network mode fell back to "2G preferred" after every boot (2026-11-24, RESOLVED)

The mode chosen in the desktop's mobile network settings (3G, 4G, 5G,
prefer 5G) lasted through ModemManager restarts and a modem firmware
restart; after a boot the settings showed 2G, 3G, 4G, 5G with 2G
preferred again. The modem keeps the mode in its EFS, which rmtfs does
not write back, and `diting-modem-setup` allowed every technology on
every boot. It has to: left alone the modem stays on GSM only, which
leaves an LTE-only carrier without service. Nothing set the preferred
technology, so it was whichever came first in the modem's acquisition
order.

Now the boot script allows what `/etc/diting/modem-mode` names, and
`diting-modem-mode.service` hands the same file to ModemManager once it
runs. That second step is needed because only ModemManager can set the
preferred technology: qmicli cannot set the acquisition order. Measured
on the modem, starting from "2G preferred":

| step | mode preference | acquisition order |
| --- | --- | --- |
| boot script alone | `umts, lte, 5gnr` | `umts, lte, 5gnr, gsm`: 3G preferred |
| then `apply-mode` | `umts, lte, 5gnr` | `5gnr, lte, umts, gsm`: 3G, 4G, 5G, prefer 5G |

Without the file every technology is allowed, as before. A mode chosen
in the desktop lasts until the next boot; to keep it, put it in the
file. Both steps were run by hand on the live modem first; the next
boot then showed 3G, 4G, 5G with 5G preferred (owner-checked; the unit
finished 50 s after boot).

## A SIM moved to the other slot while the system runs (2026-11-25, RESOLVED on the owner's phone)

First real test: a boot with the SIM in slot 2, the card moved to slot 1
at 75 s.

With the first version of the recovery (activate the session, restart
ModemManager only):

- 75 s: the SIM switch made ModemManager re-probe; its new objects failed
  with "GW primary session index unknown": no session for slot 1.
- 137 s: the watchdog's "modem gone" branch restarted ModemManager.
  Without a usable SIM it needs 70 s to expose a modem, and two polls
  without one counted as a lost modem.
- 198 s: "SIM swapped: session activated". The session on slot 1 was
  activated, ModemManager restarted, the modem registered.
- 218 s: NetworkManager dialled. Six seconds later the dial failed
  (`CallFailed`, cm 1140) and the modem began to throttle PDN calls; the
  next activation got `pdn-ipv4-call-throttled`. With
  `autoconnect-retries 1` nothing dialled after that and the watchdog
  backed off for 15 minutes: no data.
- By hand at 01:35: a modem firmware restart, then ModemManager: the
  first dial went through, 66 s after the start.

What changed in `diting-modem-redial` (device 0.7.35):

- `diting-modem-setup ensure-session` alone decides whether a card has no
  session. The check no longer waits for ModemManager to expose the
  modem, so the recovery starts within a minute of the card being
  inserted.
- The recovery restarts the modem firmware as well
  (`restart_modem_fw`, the watchdog's third level), because the modem
  keeps the state of the card that left.
- A ModemManager younger than 90 s is not "missing".

Measured afterwards with the session removed by hand: the watchdog acted
at +63 s, the modem ran again at +68 s, the session was back at +73 s,
connected at +131 s with the first dial. A real tray swap with this
version had not been done when this was written.

The test also showed two other things, each with its own section below:
ModemManager reported the active SIM slot wrongly with the card in slot
1, and the registration kept dropping with the card in either slot.

## ModemManager showed no SIM in the active slot with the SIM in slot 1 (2026-11-25, RESOLVED: modemmanager diting3)

The modem reports both physical slots as active (dual standby, mapped to
logical slots 1 and 2). `uim_get_slot_status_ready()` in `mm-shared-qmi.c`
stored every active slot as the primary one, so the last one won. With the
SIM in slot 2 that happened to be right. With it in slot 1 ModemManager
showed `slot 2: none (active)`, took no primary SIM from the slot list,
and created a second SIM object for the card from the card status
(`SIM/1`, next to `SIM/0` in slot 1). The desktop showed no SIM in the
active slot while the modem was registered and data worked. A modem and
ModemManager restart did not change that; upstream main has the same code
(checked 2026-11-25).

`packages/modemmanager/0003` takes the first active slot that has a SIM as
the primary one, the last active slot only when none of them has one;
only that SIM is active. Modems with one active slot are not affected.
Measured with diting3 and the SIM in slot 1: `slot 1: SIM/0 (active)`,
`primary-sim-slot 1`, one SIM object.

## The registration dropped every few minutes on an LTE-only carrier (2026-11-25, RESOLVED on the owner's phone)

With the China Telecom SIM the modem registered, held it for 22 seconds to
4 minutes 44 seconds, then searched for minutes (12 minutes from 22:04,
more than 10 from 22:55), over and over,
in whichever slot the card was. ModemManager reported
`network-rejection-error: cs-domain-not-available`; RSRP was -84 dBm while
registered, so not coverage, and it happened in a boot without a single
suspend. The modem was voice-centric with the CS and PS domains and CS
voice preferred (where it takes that from was not checked), and the
network had no CS domain for it.

QMI NAS "Set System Selection Preference" has the usage, voice domain and
service domain preferences as fields (0x21, 0x23, 0x18); qmicli does not
send them. `diting-nas-pref` does (python3-gi with gir1.2-qmi-1.0).
`usage="data"` and `service_domain="ps-only"` in `/etc/diting/modem-mode`
are applied by `diting-modem-setup` on every boot (device 0.7.35); the
modem keeps them over ModemManager and modem firmware restarts.

- Before: 2 losses in 10 minutes. After, in 67 minutes: none on its own;
  the two longest stretches between ModemManager restarts, 14 and 15
  minutes, stayed registered; no network rejection reported any more.
- 7 blips of 5 to 24 seconds in that hour, each 22 to 24 seconds after
  one of seven ModemManager starts. ModemManager's start makes the modem
  re-select once; it is seen in earlier logs too.
- Not isolated which of the two settings matters; the voice domain is
  still CS preferred. Calls do not work in this mode: next section.
- The modem applies the fields asynchronously and invalidates the QMI
  client that asked, and writing them reorders the acquisition order
  (the preferred technology became 3G once). At boot
  `diting-modem-mode.service` sets the preferred technology after them;
  by hand, `diting-modem-setup apply-mode` does the same.

Not taken: the carrier configuration. The firmware has
`mcfg_sw/generic/China/CT/Commercial/VoLTE_OpenMkt`, the modem had no
China Telecom configuration loaded, but `qmicli --pdc-load-config`
segfaults: libqmi 1.38 frees the pointer into the mapped file after
computing the checksum (`qmicli-pdc.c`, `load_config_file_from_string`;
upstream main has it too).

## A ModemManager restart cost five minutes of mobile data (2026-11-25, RESOLVED)

Every ModemManager restart with a data connection up made the first dial
of the new ModemManager fail after six seconds (`CallFailed`, cm 1140),
the next ones `pdn-ipv4-call-throttled` / `pdn-ipv6-call-throttled`; five
of five, on upgrade, on restart by hand and after the crashes of
2026-11-24. A dial five minutes later went through (02:31:49, 02:46:15).
A restart with no connection up was followed by a good first dial, four
of four. The 15-minute back-off of `diting-modem-redial` was waiting for
this.

Not a call left in the modem: read through a WDS client bound to mux id
1, the call is `disconnected` within a second of ModemManager dying. What
matters is how it ended. A disconnect by the ModemManager that owns it
(`nmcli connection down`) was followed by a good dial three seconds
later.

- `diting-mm-stop` is now `ExecStop=` of ModemManager.service (drop-in
  `50-diting-clean-disconnect.conf`): it deactivates the gsm connection
  through the running ModemManager (`nmcli --wait 10 connection down`),
  then sends it SIGTERM. With `ExecStop=` set systemd sends no signal of
  its own. A first version said `nmcli --timeout` (there is no such
  option) and let the error through: the connection stayed up.
- NetworkManager stops auto-activating a connection it deactivated on
  request, so nothing dialled once ModemManager was back.
  `diting-modem-redial` now dials at once in its first three polls after
  ModemManager was started, whatever its back-off. Its first version
  waited for two polls and honoured the back-off; 11 minutes without data.

Measured with a connection up, `systemctl restart ModemManager`: the
hook's disconnect, the restart, the watchdog's dial 59 s later, connected
77 s after the restart, the first dial through; again 87 s. No throttled
line. A crash or a SIGKILL cannot be intercepted: the old five minutes
then.

One case is not covered (2026-11-25, 21:35): a connection that was
already dead, connected with no packets. The restart of ModemManager by
`diting-modem-redial` ran the hook's disconnect, and the two dials after
it were throttled all the same; data came 2 min 38 s after the restart.
The record of the day has the sequence.

## Calls on China Telecom: 47 seconds of dialling, then terminated (2026-11-25, OPEN)

`mmcli -m any --voice-create-call` as root (as a user over SSH PolicyKit
refuses it): the call stays in `dialing` for 47 s, then `terminated
(unknown)`; it never left the dialing state, so the number was not
alerted. The PS attachment blips when the call starts (attached,
detached, attached again within 0.6 s). With data-centric usage and PS
only there is no CS voice, and the network reported no CS domain: calls
need VoLTE, i.e. IMS. SMS was not tested.

What there is, and what is missing:

- The modem runs the IMS services (IMSA answers `InvalidOperation` until
  a client is bound to it).
- libqmi 1.38 queries only: IMS registration status, IMS services status,
  the IMS service enable setting, and the IMS PDN (`imsdcm`).
- The IMS stack itself, SIP registration and call control, is in the modem
  firmware, not on the AP: `modem.mbn` has the SIP stack and the
  registration manager, and the vendor libraries of Android have no SIP.
  What the AP has is the IMS bearer (APN `ims`) and a QMI service for the
  modem, 0x302. Both were done by hand on this image; the modem still does
  not register. Next section.
- `diting-voice-call` starts the audio graphs while ModemManager has a
  call; it has not been exercised here.

## VoLTE: the IMS bearer is the AP's to bring up, the registration is not started (2026-11-25, OPEN)

Read from the vendor libraries of this phone (`lib-imscommon`,
`lib-imsservice`, `libdsi_netctrl`, `libqdi`, `libqmiservices`) with
Ghidra, and tried on the modem with raw QMI over QRTR.

- The AP hosts QMI service 0x302 (`imsdcm`; libqmi's definitions have its
  three messages since 1.37). As soon as it is there the modem sends 0x23
  (its link-local address and port 9099), 0x2e (register app state) and
  0x34 (RCS service mask). The daemon of this phone answers 0x2e with the
  result alone (and sets a property for the framework); an older daemon,
  in a trace of another phone, answered `0x10 = 0x5f` and its modem then
  asked for the bearer (0x20). Both answers were given here; the modem
  never asks. The link-local handshake on that service is for RCS, not
  for registration.
- The IMS bearer the modem accepts: `Start Network` with APN `ims`, IP
  family IPv6 (TLV 0x19 = 6), extended technology preference link-local
  (TLV 0x34 = 0x8888) and call type embedded (TLV 0x35 = 1), after
  `Bind Subscription` and `Bind Mux Data Port`: result 0. The same
  without TLV 0x34 is `CallFailed`, verbose 2/210, "IPv6 PDN call
  disallowed"; IPv4 is 2/208, "IPv4 PDN call disallowed": the IMS APN of
  China Telecom takes IPv6, and only as link-local. The bearer has no
  global address: `Get Current Settings` gives a `fe80::`/64 address and
  gateway. Android's library asks the modem first with WDS 0xFFF2 (route
  look up); the modem answers result 0 and no mux id. With the call up
  and nothing else done for six minutes, then with 0x302 hosted for
  three and a half minutes more, the modem did not restart; the data call
  is not affected.
- A `PDP Activate` indication sent on 0x302 by hand, with the bearer up
  and the handshake answered, changes nothing. Its PDP id is the one the
  AP gives when it answers the modem's own `PDP Activate Request`, and
  the modem never sends one here.
- Not what starts the modem: the IMS settings (voice over LTE, SMS, XCAP,
  service and autoconfig enabled, read back as enabled); NAS
  voice-centric, IMS PS voice preferred, CS and PS for a minute; the
  bearer and the handshake together; IMSA indications registered for
  ninety seconds. IMSA says `not-registered`, error 0, and
  `ue_to_tas_service_status` `available` on WWAN: no attempt is made.
- `rmtfs` runs with `-r -P -s`. In rmtfs 1.1.1 `-P` means the raw EFS
  partitions and `-r` read-only: the modem starts from the Android EFS
  as it is on disk, and what is written goes to memory only, so a reboot
  drops it. PDC lists no software configuration selected; to Get Default
  Config Info the modem answers `SW_DEFAULT`. The 25 software
  configurations of the EFS have names through Get Config Info; the one
  for China Telecom is `VoLTE_OPNMKT_CT`, id `5B411D9B…`. The AP side
  has none: the `mbnconfig` partition is all zeros and `cust` has no
  mcfg tree.
- The carrier configuration applied the way the RIL of the phone does it
  (`libxiaomi_qcril.so`): PDC Set Selected, then PDC Activate 0x27 with
  activation type 0. The modem applies it online: NAS becomes CS and PS,
  voice-centric, IMS PS voice preferred, the profiles become `ctnet`,
  `IMS`, `ctwap`, `sos`, and IMSA and IMS settings stay up. The modem
  camps on LTE and still does not register or ask for the bearer. Done
  with a modem stop and start instead, it came up without IMSA (0x21)
  and IMS settings (0x12), with a network rejection on LTE and without
  the selection. PDC Deactivate 0x2B holds only until the next modem
  restart, which brings the configuration back and resets the NAS
  fields; after the activation PDC lists no platform configuration any
  more, where one was active before. A reboot undoes all of it.
- What else the RIL does at start, replayed without effect: PDC 0x2E
  switches the modem's auto selection on (the RIL reads the state from
  EFS, `/nv/item_files/mcfg/mcfg_autoselect_by_uim`); after a modem
  restart with it on, the handshake on 0x302 ran 0x23, 0x34, 0x23, 0x2e,
  0x34, 0x33 as in the trace of the other phone, then stopped, and
  nothing was selected. IMS settings 0x2A with TLVs 0x11, 0x1F, 0x2D,
  0x31 set, as the RIL's IMS module does at its start. "Set IMS
  registration" of the RIL is IMS settings 0x8F with "service enabled"
  for the registered state, sent after NAS voice domain PS preferred;
  both were set.
- The EFS can be read with the service the RIL uses for it: Xiaomi's
  extension service 0xFFE4, message 0x02, command 4 in the payload.
  `/nv/item_files/ims/IMS_enable` and `ims_operation_mode` are 0, on
  both subscriptions.
- The firmware's own carrier rules map 460-03/05/11/12 to `CT`,
  `volte="true"`, carrier index 19.
- Not found: what starts the registration.

Two accidents while trying, for the record:

- The rmnet driver keeps the data format per physical port, and
  `rmnet_newlink` resets it to the default for every link created without
  flags. `ip link add link rmnet_ipa0 … type rmnet mux_id N` without
  `ingress-deaggregation on ingress-mapv5-checksum on
  egress-mapv5-checksum on` (the flags of ModemManager's link) made the AP
  send every frame in a format the modem's IPA does not expect. The modem
  stopped with `IPA Assert … IRQ_STTS: 0x00016080` twice (16:22, 16:41)
  and remoteproc recovered it both times. A link on rmnet_ipa0 is only
  added with those flags.
- A raw `Set System Selection Preference` with the mode mask 0x0004, meant
  as LTE only: in libqmi's layout gsm is 2, umts 4, lte 8, td-scdma 16,
  5gnr 32. The restore, 0x0016, has neither LTE nor 5G, and writes of
  0x002C did not take until ModemManager set the modes: eight minutes
  without service (17:16 to 17:24). Modes are changed through
  ModemManager, `mmcli -m 0 --set-allowed-modes="3g|4g|5g"
  --set-preferred-mode="5g"` as root, not with raw QMI.

The tools are in the repository's `tools/ims/`, not in the image:
`diting-dcm.py` (hosts 0x302, answers the modem, sends indications),
`diting-imshelper.py` (the same, and brings the bearer and its link up by
itself when the modem asks), `diting-imscall.py` (the bearer and its
link with the port's flags; stops both on exit), `diting-rawqmi.py`,
`diting-ims.py` (status, settings, PDC), `diting-pdc.py` and
`diting-pdc-names.py` (carrier configurations: list, selected, default,
names), `diting-efs.py` (reads EFS items).

## The day of 2026-11-25 on ModemManager and IMS: what changed, what was tried (RECORD)

### What changed in the image

Three commits, all on `main`, not pushed when this was written:

- `480bf10` modemmanager diting3: patch `0003` in
  `packages/modemmanager/`, `src/mm-shared-qmi.c`, the first active slot
  with a SIM is the primary one (+20/−6); README and
  `build-modemmanager.sh` with it.
- `b5ab5d9` device 0.7.35: `diting-mm-stop` as the stop hook of
  ModemManager (`50-diting-clean-disconnect.conf`), `diting-modem-redial`
  with the dial after a ModemManager start and the session activation on
  a SIM swap, `diting-modem-setup` keeping the network mode
  (`diting-modem-mode.service`), `diting-nas-pref`. No ModemManager source
  in it: these fixes are scripts and units around ModemManager.
- `244bb83` docs: the sections of 2026-11-24 and 2026-11-25 above.

The patches of ModemManager are quilt patches kept next to Ubuntu's
source archives in `packages/modemmanager/`, not in a source tree:
`build-modemmanager.sh` copies them into `debian/patches` of the archive
version and builds `1.25.95-1ubuntu1diting3`. `0001` came with `739cc5b`
(2026-10-14), `0002` with `2f6d917` (2026-11-22), `0003` with `480bf10`.

With all of it installed, the phone was rebooted once, at 21:12. The
mode and the NAS fields were the configured ones, and the shutdown
before had gone through the hook's disconnect (NetworkManager
deactivated the connection as ModemManager stopped, 21:12:16). The dial
after that boot was not clean, from the journal: the first two attempts,
82 s and 137 s after boot, were refused as `pdn-ipv4-call-throttled` and
`pdn-ipv6-call-throttled`, data was up at 199 s, and `diting-modem-redial`
backed off for the throttle at 21:17:02.

### What was tried on IMS, in order

All of it with tools outside the image and raw QMI; nothing of it is in
the image. The modem's EFS is a copy in memory (`rmtfs -r`), so every
write below lasted until the reboot at the end.

1. 16:15 to 16:18. `Start Network` for APN `ims` with a client type in
   `Bind Mux Data Port` (TLV 0x13: none, 1, 2, 255), on mux 20 to 27:
   refused, 2/208, 2/241 or 2/236. The WDS route look up 0xFFF2 answers
   result 0 for `ims` with IPv6 and the link-local preference only.
2. 16:18. With TLV 0x34 = 0x8888: accepted (handle 0x120e3cd0, mux 21);
   the same call on mux 0 gave the same handle.
3. 16:21. 0x302 hosted: the handshake. 16:22: the first modem crash (the
   rmnet link without flags), recovered by remoteproc.
4. 16:28 to 16:38. The bearer alone for six minutes, then with 0x302
   hosted for three and a half: no crash. 16:41: the second crash, the
   same mistake with the link up.
5. 16:46 to 16:51. Bearer, link with the flags, the modem's address on
   it; `PDP Activate` and `Address Change` indications, first with a
   wrong layout, then with the right one (instance 1, the address the
   network gave): no reaction. A probe left a second bearer without an
   owner; removed by a modem restart at 17:03.
6. 17:04. The whole sequence once more from a modem restart: not
   registered.
7. 17:12. NAS voice-centric, IMS PS voice preferred, CS and PS for a
   minute (a first attempt at 17:08 had not taken): not registered, the
   owner's fields written back.
8. 17:16 to 17:24. The mode mask mistake: eight minutes without service
   (above).
9. 17:29 to 17:37. `VoLTE_OPNMKT_CT` selected and the modem stopped and
   started: applied, but no IMSA and no IMS settings, a network
   rejection on LTE, no selection afterwards. A second start: generic.
10. 17:50, 20:37, 20:59. 0x2e answered with `0x5f`: no change.
11. 19:42 to 19:45. The modem's auto selection switched on (PDC 0x2E),
    then a modem restart: nothing selected; the handshake in the order
    of the other phone's trace at the activation only.
12. 20:24 to 20:31. The carrier configuration selected and activated
    online; `Start Network` without the link-local preference refused
    with the named reasons; bearer, link and indications once more: not
    registered.
13. 20:50 to 20:53. IMS settings 0x2A as the RIL sends it; EFS items
    read. 20:56: IMSA indications registered for ninety seconds.
14. 21:00 to 21:09. Deactivate, auto selection off, a modem restart: the
    configuration came back with the NAS fields of the carrier, and no
    platform configuration; activate for the platform and an empty
    selected list: no change.
15. 21:12. The phone rebooted to drop all of it.
16. 21:44 to 21:54. The tools, collected into the repository
    (`tools/ims/`, `8e2a810`), run once more as they are there: the
    read-only requests; 0x302 hosted three times for 3 to 15 s, the modem
    sending 0x23, 0x2e and 0x34 at once each time; one IMS data call for
    30 s on mux 12, accepted and stopped, its link deleted. Not
    registered.

Counted in the trials above: two modem crashes, five modem restarts by
hand, one reboot; and two recoveries, not by hand, of
`diting-modem-redial` after the reboot (next section).

### The cellular connection after the reboot: two recoveries by diting-modem-redial

`diting-modem-redial` probes the cellular path once a minute with a ping
bound to `qmapmux0.0`, and acts when three probes fail while
NetworkManager shows the connection activated ("connected, no packets"):
the first time it restarts ModemManager, the second time the modem
firmware too. Both happened in the boot of 21:12:

- 21:16:01: data up. 21:17:02: back-off for 15 minutes, for a throttled
  dial in ModemManager's log.
- 21:33 to 21:35: three probes failed. 21:35:11: ModemManager
  restarted. The hook's disconnect ran (NetworkManager deactivated the
  connection at 21:35:11), and the two dials after it were throttled all
  the same (21:35:48, 21:36:48). 21:37:49: data up, 2 min 38 s after the
  restart. 21:39:52: back-off again, during which nothing probes the
  path.
- 21:54:53 to 21:56:58: the first three probes after the back-off
  failed. 21:56:59: the modem firmware stopped and started, ModemManager
  restarted at 21:57:16; registered at 21:57:55, data up at 21:58:09 on
  the first dial, no throttle. A ping bound to `qmapmux0.0` was answered
  at 21:59:45.

What made the path dead is not determined. Neither connection was probed
between its dial and the failed probes that ended it: the back-off
followed each dial. Both were dialled after two throttled attempts; the
one after the restart of the firmware, on the first dial, has held. Each
may have come up dead, as the header of `diting-modem-redial` describes
for a fresh bearer after a mid-session disconnect, or died later. What
ran on the modem in those windows: a read-only check at 21:27 (the
selected carrier configuration, NAS queries) in the first, the tools of
item 16 in the second. In the boot before, from 17:04 to 21:12, the same
probe found nothing wrong in four hours of IMS trials, the IMS data call
included. The layers known before this day are in CN-ADAPTATION.md
("zombie bearers after redial", the network's PDN throttle); here the
watchdog did what it is there for, twice in 22 minutes.

A check that proved nothing: after item 16, pings to 223.5.5.5 were
answered, and the path was taken as fine. They left over Wi-Fi, the
default route of the lower metric; only a ping bound to `qmapmux0.0`
says something about the cellular path.

A probe of its own then, with no IMS tool running: a ping bound to
`qmapmux0.0` every 8 s from 22:03:14 to 22:20:13, 125 of them, all
answered. The connection of 21:58:09 was alive from its fifth minute to
its twenty-second; the two before were first found dead 17 minutes after
their dial, unprobed until then.

### diting-hardware-recovery: the USB controller reset every two minutes, one reset oopsed the kernel

Not ModemManager, but the same day on the same phone. Found at 21:42;
the fix is device 0.7.36, and what is verified of it is below.

- `check_usb` took `usb0` without carrier for a stuck gadget whenever
  the Type-C data role contains "device". It does in both roles of this
  kernel (7.2.10): the current role is the one in brackets, `host
  [device]` is the device role and `[host] device` the host role. So the
  check was "usb0 has no carrier", and there is none as a matter of
  course with nothing on the cable or with a charger: no host ever
  attaches the gadget. `recover_usb`, an unbind and a bind of `dwc3-qcom`
  and `diting-usb-gadget start`, ran every 126 s: 15 times in the boot of
  21:12 from 21:14:53 on, 97 times between 05:41 and 09:47 in the boot
  before. In the journal back to 2026-11-22 there is no USB reset before
  those: none is on record that helped.
- 21:42:16: one of those binds oopsed the kernel: `Unable to handle
  kernel NULL pointer dereference at virtual address 0x10` in
  `usb_ep_alloc_request`, called from `composite_dev_prepare` and
  `configfs_composite_bind` under `dwc3_qcom_probe`: the gadget was
  still bound and waiting for its controller, and was bound again in the
  probe of the next one. The endpoint it was given was NULL (x0 in the
  trace), the one `composite_dev_prepare` takes from the gadget. The
  oops killed the script (SIGSEGV); systemd started it again at
  21:42:26.
- 21:44:26: the next reset began and never logged "recovery done". The
  script (`/bin/sh`, PID 8977) has been in state D since, most likely in
  the write to the driver's `bind` or `unbind`, the only steps of the
  reset that run without a child process. It cannot be stopped, so the
  next shutdown may wait on it.

The fix:

- `check_usb` counts `usb0` without carrier as stuck only when a host
  has the gadget: the UDC it is bound to says so with a state other than
  "not attached" (`/sys/class/udc/<udc>/state`). With nothing on the
  cable, with a charger, or in host mode (no UDC), nothing is touched.
- `recover_usb` takes the gadget down first (`diting-usb-gadget stop`),
  then unbinds and binds `dwc3-qcom`, then brings the gadget up again;
  it logs when the gadget is bound to no controller afterwards.

Verified on the phone:

- `check_usb` with a fake tree, eight cases as intended.
- In the boot with the wedged controller, the new script run by hand for
  340 s in the state that had produced the resets (no carrier, UDC "not
  attached", device role): five polls, no reset.
- The phone was rebooted for the rest (22:49). With the script in state
  D the shutdown took three minutes longer, two timeouts of 90 s, and
  went through. With a host on the cable and the gadget taken (UDC
  "configured", carrier on `usb0`), `recover_usb` run by hand: 7 s, the
  gadget taken down, the controller unbound and bound, the gadget up and
  bound again; no oops, nothing left in state D, the watchdog's unit
  untouched. Seven seconds after it the UDC was still "not attached"; the
  host had the gadget again within 27 s, with the carrier, and the Mac
  was answered at 172.16.42.1.
- Not produced: the watchdog firing on its own. That takes a host that
  has the gadget without bringing `usb0` up. `ip link set usb0 down` is
  not that: an interface that is down shows no NO-CARRIER either, and
  the watchdog left it alone, as it should.

Left as it is: a host that has the gadget but never brings its network
interface up leaves `usb0` without carrier, and the reset would repeat
every 126 s, as before the fix. A limit on consecutive resets would stop
that. And after a reset NetworkManager shows `usb0` disconnected, with
the gadget script's own 172.16.42.1/24 on it: `recover_usb` starts the
script without the empty `DITING_USB_ADDR` of its unit. So it was before
the fix, and the Mac is reached through it all the same.

Seen again on another boot (2026-11-27, booted 21:11:50, device 0.7.36 on the
phone), in another place. At 138 s, while the gadget was being bound by a
write to its `UDC`, the kernel oopsed on the path above (`usb_ep_alloc_request`
with x0 = 0, from `composite_dev_prepare` and `configfs_composite_bind` under
`gadget_bind_driver`); before it came "dwc3-qcom a600000.usb: remote wakeup not
configured" at 69 s and "Configuration mismatch. dr_mode forced to gadget" at
135 s. Since then `usb0` does not exist, the UDC is "not attached", and every
read of the gadget's `UDC` blocks in the kernel (`gadget_dev_desc_UDC_show`):
the recovery script's own `cat` has been in state D since 21:14:08, so its
loop is stuck, and a diagnostic that tried the same read under a timeout left
a second one (a process in D cannot be killed; both go at the next reboot).
The Mac was reached over Wi-Fi. Evidence: `usb-gadget-stuck-2026-11-27.txt`
in `liuqin-study/raw/vaenc-eval/rustdesk-2026-11-27/` of the workspace.

The phone's package: dpkg has had 0.7.26 since 2026-11-21. The files of
the later versions were copied onto it by hand, 0.7.36's as well: a deb
upgrade runs `update-initramfs`, and with it the hook that writes the
boot images.

### The phone at the end

After the reboot of 21:12: mode UMTS, LTE, 5G with 5G preferred; PS
only, data-centric, CS preferred; registered on 5G, at home; no modem
crash since boot; no IMS link; the rmnet port's data format as
ModemManager left it; nothing left in `/tmp` and `/run` from the trials.
The cellular connection is the one of 21:58:09, after the second
recovery, probed as above. The mode and the NAS fields were read again
at 22:20, after the restart of the firmware: unchanged.

Rebooted again at 22:49, for the USB fix. This time the first dial went
through: data up 57 s after boot, no throttled line. Registered on 5G,
the modes and the NAS fields as before, pings bound to `qmapmux0.0`
answered at 23:01. A host is on the cable: the gadget is configured,
`usb0` has its carrier, and the Mac reaches the phone at 172.16.42.1.
The watchdog runs the fixed script; nothing is left in `/tmp` and
`/run`.

### The owner's observation

The owner watched the cellular network over this day of debugging and
found it very stable (their words, 21:16). The journal of the same
evening has the two recoveries above, at 21:35 and 21:57.

## The modem dropped off the network every few minutes after a reinstall of the rootfs (2026-11-26, FIXED on the owner's phone)

The owner saw the modem disconnect and connect again, again and again,
and asked why, the modem patches being in place (2026-11-27). Nothing in
the kernel, the modem or ModemManager was at fault: the rootfs had been
installed again that evening, and `/etc/diting/modem-mode`, which no
package carries ("Configuration the owner sets per phone", above), was
gone with it. Times are the phone's clock, which had had no NTP reply
since the reinstall (the entry on the PMK8350 RTC): it was 26 minutes
behind when measured the next day.

- 19:30:39: the first boot of the new rootfs, the one after it from
  19:33:20. 19:31:45: `diting-modem-mode.service` skipped,
  `ConditionPathExists` not met. So the modem was left as it was,
  registering for voice and data, on a carrier (China Telecom, 46011) that
  has a network for data only.
- 19:36:51: the first refusal, `cs-domain-not-available (18)`, on LTE.
  Four such lines to 21:19:01; 21 times the registration went from home to
  searching and back; 27 times "registration in network failed: Network
  timeout".
- `diting-modem-redial` recovered eight times, 19:55:41 to 21:16:05: five
  restarts of ModemManager, three of the modem firmware. Each put the
  modem back on the same network with the same preference, and the drops
  went on.
- 21:26:45: the file written back as it was (`allowed="3g|4g|5g"`,
  `preferred="5g"`, `usage="data"`, `service_domain="ps-only"`) and
  `diting-modem-setup` run by hand with `apply-mode`. 21:26:51:
  registered. To 00:04 the next day, two hours and a half: no refusal, no
  drop, no recovery; EPS UE mode ps-2, registered at home on CHN-CT.

What the watchdog saw here it cannot mend by itself: it finds a dead data
path, not a registration the network keeps refusing, and the owner chose
not to have it react to this refusal. What is done instead:

- **Cellular Settings** (`packages/cellular-settings`, 2026-11-27): on
  its Network page "EPS only, data-centric", Apply, and "Keep for next
  boot" writes the file from the desktop session without a password. It
  is on the owner's phone since 2026-11-26 and in every rootfs from
  `make rootfs` on. After a reinstall: the app first, then the APN.
- `release/INSTALL.md` and the runbook of CN-ADAPTATION.md say so.

Two things of ModemManager came up while the app was written; the package's
README has them in full.

- **`SetEpsUeModeOperation` answers success and the modem does not
  change** (OPEN). Twice on 2026-11-26, with the data connection up.
  `diting-nas-pref` does change it, and reads it back until the modem
  agrees; the app uses the tool and ModemManager's method only where the
  tool is not. Why the method fails was not looked into.
- **4G alone, 5G alone and 4G with 5G are not in `SupportedModes` of this
  modem** (OPEN, and the owner stays without them): `SetCurrentModes`
  refuses any pair outside that list, and for a "multimode" device
  ModemManager leaves those three out. The desktop's settings show the
  same list. A local patch to ModemManager was written and dropped on
  2026-11-27; it is not in the tree.

## VoLTE follow-up on Debian 13 (2026-12-02, OPEN)

See [MODEM-VOLTE.md](MODEM-VOLTE.md) for the consolidated reference (Debian 13 status, rooted Android `strace`/Diag captures, `diting-efs.py` fix, and next steps).

Tested on Debian 13 (`Linux 7.3.6-diting`, `MPSS.DE.2.0.c1-00381-WAIPIO_GEN_PACK-1.82267.44`).

### What changed and what now works

- **Active carrier config at boot**: PDC already had both the platform config (`2ef52402…`, `DSDA_Hybrid-LA-Waipio`) and the China Telecom software config (`6662fe3f…`, `hVoLTE_OPNMKT_CT`) selected and active, with 3GPP profiles `ctnet`, `IMS`, `ctwap`, `sos`.
- **Modem now requests the `IMS` bearer on `0x302` (`imsdcm`)**: As soon as `diting-dcm.py` / `diting-imshelper.py` hosts service `0x302`, the modem sends `0x0023` (link-local address, port 9099), `0x002e`, `0x0034`, and within ~2 s sends `0x0020` (`PDP Activate Request` for `apn="IMS"`, `profile=0xffff0002`, `ip_family=1`). When switched to low-power mode, the modem sends `0x0021` (`PDP Deactivate Request`) for `pdp_id=20`, confirming it tracks the `0x0020` response and indications.
- **Real `IMS` PDN brought up (`diting-imshelper.py`, `d7849cb`)**:
  - Fixed `dcm.ctypes.set_errno(0)` and added a default `rmnet` port-flags fallback in `diting-imshelper.py`.
  - Replaced the link-local-only `Start Network` (`TLV 0x34=0x8888`) with `TLV 0x31=2` (3GPP profile 2: `IMS`) + `TLV 0x19=6` (IPv6). On China Telecom, `Start Network` succeeds (`result 0`) and `Get Current Settings` (`0x002D`) returns a global IPv6 address (`240e:57c:…/64`), gateway, DNS, and real P-CSCF IPv6 addresses (`240e:00f8:f805::5`, `240e:00f8:f005:1000::7`).
  - By contrast, `mmcli` cannot bring up this bearer: `apn=IMS,ip-type=ipv6` fails with `ipv6 error: prefix-unavailable`, and adding `profile-id=2` fails with `pdn-ipv4-call-disallowed: IPv6 only allowed`.

### What was ruled out

- **5G SA vs. 4G LTE and NAS attach state**: Switching to `3g|4g` (LTE, `IMS voice support: yes`) with `diting-nas-pref usage=voice service-domain=cs-ps voice-domain=ps-preferred`, toggling `low-power`/`online` for a fresh LTE attach, and then running `diting-imshelper.py` still produces no `IMSA` registration or indication (`not-registered`, error `0`), and `ims12` sees `0` RX packets. Dialing `10000` in this state fails immediately with `QMI protocol error (13): 'NoNetworkFound'`.
- **`IMSS` (`0x12`) enablement and `0x008F` `error 0x3a`**:
  - `GET_SUPPORTED_FIELDS` (`0x001F`) for `0x008F` and `0x0090` shows `0x08` in `idl_tlvs.py` corresponds to optional `TLV 0x18` (`0x19` in `0x0090`), not mandatory `TLV 0x08` (which returns `error 0x3a` / 58).
  - Sending `0x008F` `TLV 0x18=1` returns `0` (success), and `0x0090` already reports `0x11=1` (VoLTE), `0x12=1` (VT), `0x13=1` (SMS), `0x19=1` (`ims_service_enabled`), `0x1a=1`, `0x1b=1`. `diting-ims.py` prints `registration_service_enabled: (not in the reply)` because `libqmi` checks `TLV 0x09` rather than `0x19`.
  - Queries `0x005E`, `0x0068`–`0x008a` show SIP/RegMgr/RTP/Voice configs are populated by `hVoLTE_OPNMKT_CT`; `UIM` (`usim` + `csim`) and `DSD` (`0x2A`) are normal.
- **Other QMI / `0x302` variations**:
  - Hosting `0x28` (`imsrtp`) causes the modem to send `0x0020` (`IMS_RTP_INITIALIZE_REQ`), which succeeds with `result 0`, without triggering `IMSA` registration.
  - Sending `0x302` `indication 0x0020` with `txn=1` and without `0x0024` (`Address Change`) also produces no `IMSA` registration.
  - `/nv/item_files/ims/IMS_enable` and `ims_operation_mode` remain `0x00`; attempting to write `IMS_enable=1` via `0xFFE4` (`xiaomi_efs_write`) returns `result 0` with `0` bytes written and reads back `0x00`.

### Diag investigation and next steps

- **Modem Diag on mainline Linux (`7.3.6-diting`)**:
  - There is no `/dev/diag*` (`diagchar` is not in the mainline kernel) and no `DIAG_*` channel announced by MPSS (`4080000.remoteproc:glink-edge` only exposes `DATA1`–`DATA4`, `DATA11`, `DS`, `IPCRTR`, `LOOPBACK_CTL_MPSS`, `modem_apps`, `SSM_RTR_MODEM_APPS`, `rpmsg_ctrl.0.0`).
  - Attempting to open `DIAG_CTRL`/`DIAG_CNTL`/`DIAG_CMD`/`DIAG_DATA` via `/dev/rpmsg_ctrl3` fails with `EINVAL` (and `DIAG_DATA` triggered an MPSS assert in `glink_channel_migration.c:602`, recovered by remoteproc).
  - `qrtr-lookup` has no `DIAG_SERVICE_ID` (`4097` / `0x1001`) needed by `linux-msm/diag` (`diag-router`'s `peripheral-qrtr.c`), and `QDMA` (`0x4B`) `0x001E` returns `error 57`.
- **Community comparison (`OpenIMSd` / `81voltd`)**: `81voltd` (`0x302` + ModemManager) uses the same `IMSDCM` flow already covered by `diting-imshelper.py` (with `diting` using 48-byte fixed `Address Info` per `lib-imscommon.so`).
- **Next steps**: Without modem Diag on mainline Linux, the AP side cannot observe why `modem.mbn` does not send SIP `REGISTER` after `indication 0x0020`. The most direct path forward is capturing `logcat -b radio` (`imsdaemon`/`qcrilNrd`) or `diag_mdlog` on Android with the same SIM/carrier to compare the exact startup/registration sequence and `IMS_enable` state.

### Android (HyperOS `OS3.0.3.0.VLFCNXM_15.0`, rooted) comparison (2026-12-03)

- **Same-SIM VoLTE/VoNR works on Android**: With the second China Telecom SIM (`46011`, `ICCID: 89860321760202533123`)—which on Debian 13 did not trigger `0x0020` and failed `WDS Start Network` (`profile=2`) with `IPV6_PREFIX_UNAVAILABLE`—Android registers IMS (`isImsRegistered=true`) on `NR_SA` (`mVopsSupport=1`).
- **`0xFFE4` EFS offset bug fixed in `tools/ims/diting-efs.py`**: Probing `0xFFE4` on rooted Android showed `TLV 0x10` has a **20-byte** header (`[12..19]` are 8 zero/padding bytes) before file payload (`data[20:]`). Previously `diting-efs.py` sliced `data[12:]`, misreading the header byte `0x00` as file data. On working Android, `/nv/item_files/ims/IMS_enable` reads `0x01` and `/nv/item_files/ims/ims_operation_mode` reads `0x02`.
- **Android `imsdaemon` (`0x302`) and `RILJ`/`netmgrd` flow**:
  - At startup, `imsd` sends `QMI_IMSS` (`0x12`) `0x008F` (`settingsId: 143`, `key: 414`, `value: 1`) along with `volte_enabled=1`, `mobile_data_enabled=1`, `ut_enabled=1`, `sms_enabled=1`, `call_mode_preference=1`.
  - On airplane-mode re-attach, `strace` on `imsdaemon`/`qcrilNrd`/`netmgrd` captured the exact QMI sequence:
    1. `qcrilNrd` sends `QMI_IMSS` (`0x12`) `0x0089` (`SET_USER_AGENT` = `"Xiaomi_Redmi K50 Ultra_OS3.0.3.0.VLFCNXM"`).
    2. MPSS (`port=87`) sends `0x302` `0x0020` (`APN="IMS"`, `profile=0xffff0002`, `ip_family=1`). `imsdaemon` replies `RSP 0x0020` (`pdp_id=21`).
    3. `imsdaemon` binds `WDS` (`0x0001`) via `0x00A2` (`ep_type=4`, `iface=1`, `mux_id=2`, where `netmgrd` already brought up `rmnet_data1`), `0x00AF` (`sub=1`), `0x004D`/`0x00B0`, and calls `WDS 0x0020` with `0x19=06 0x31=02 0x32=ff 0x35=01` (`XTENDED_TECH_PREF=1`), getting `240e:57c:…` in 13 ms.
    4. `imsdaemon` sends `IND 0x0020` (`result=0`, `pdp_id=21`, `ip_family=1`, ASCII IPv6 address) without sending `0x0024`.
    5. 8 ms later MPSS sends `IMSA` (`0x0021`) `0x0026` (`PDP_STATUS=1`) and `0x0023` (`REGISTERING`), and 0.85 s later `0x0023` (`REGISTERED`, `sip:+86…@gd.ims.mnc011.mcc460.3gppnetwork.org`).
- **Diag (`0x1001`) on Android**: Android `/sys/bus/rpmsg/devices/` exposes the exact same MPSS GLINK channels as mainline Linux (`DATA1`–`DATA4`, `DATA11`, `DS`, `IPCRTR`, `LOOPBACK_CTL_MPSS`, `SSM_RTR_MODEM_APPS`, `modem_apps`) and has no `/dev/diag*`, yet `node=0` on Android QRTR announces `svc=0x1001` (`4097`, `DIAG_SERVICE_ID`, `port=28`/`31`) alongside `/vendor/bin/diag-router` (`mhi_1103_00.01.00_pipe_4` + QRTR).
