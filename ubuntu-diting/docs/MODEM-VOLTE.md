# Modem, VoLTE/VoNR, and SMS Reference (`diting` / SM8475)

Status: **5G SA / LTE data, VoLTE/VoNR IMS registration, VoLTE/VoNR dialing (`10000` -> `active`), and SMS sending (`10001` -> `sent`) now work on Debian 13; voice audio routing and systemd service packaging remain.**  
Hardware: Xiaomi 12T Pro / Redmi K50 Ultra (`diting`, SM8475), baseband `MPSS.DE.2.0.c1-00381-WAIPIO_GEN_PACK-1.82267.44`.  
Tested carrier: China Telecom (`46011` / `CHN-CT`), PDC software config `hVoLTE_OPNMKT_CT` (`6662fe3fd211ab337d8614fa77a7aae186d3f801`).

---

## 1. Current State on Debian 13 (`Linux 7.3.6-diting`)

### What works
- **Packet data**: `ModemManager` (`mmcli`) connects on `5gnr` and `lte` (`ctnet`), `rmnet_ipa0` data path works.
- **NAS preferences**: `diting-nas-pref` sets `usage` (`data-centric` / `voice-centric`), `voice-domain`, and `service-domain` (`ps-only` / `cs-ps`) and reads them back until the modem agrees.
- **Carrier config (PDC `0x24`)**: `DSDA_Hybrid-LA-Waipio` (hw) and `hVoLTE_OPNMKT_CT` (sw) are active at boot on both `sub 0` and `sub 1`. 3GPP profiles present: `[1] ctnet`, `[2] IMS`, `[3] ctwap`, `[4] sos`.
- **`IMSS` (`0x12`)**: `0x008F` (`TLV 0x18=1`, `ims_service_enabled`) succeeds (`result 0`), and `0x0090` reports `0x11=1` (VoLTE), `0x12=1` (VT), `0x13=1` (SMS), `0x19=1` (`ims_service_enabled`).
- **`IMSDCM` (`0x302`) + `WDS` (`0x01`) on first SIM (Slot 1)**:
  - Hosting `0x302` via `tools/ims/diting-imshelper.py` causes MPSS to send `0x0023`, `0x002e`, `0x0034`, and `0x0020` (`PDP Activate Request`, `apn="IMS"`, `profile=0xffff0002`, `ip_family=1`).
  - `WDS Start Network` (`TLV 0x31=2`, `TLV 0x19=6`) brings up the real `IMS` PDN with a global IPv6 (`240e:57c:…/64`) and China Telecom P-CSCF (`240e:00f8:f805::5`, `240e:00f8:f005:1000::7`).

### What is blocked / unresolved on Debian 13
- **`IMSA` (`0x21`) stays `not-registered` (`error 0`)**: Even in `3g|4g` (LTE, `IMS voice support: yes`) + `voice-centric` + `cs-ps` + `0x28` (`imsrtp`) hosted + real `IMS` PDN + `indication 0x0020`, `ims12` sees `0` RX packets and `mmcli --voice-create-call='number=10000'` fails with `QMI protocol error (13): 'NoNetworkFound'`.
- **Second China Telecom SIM (`46011`, `ICCID: 89860321760202533123`)**: On Debian 13 (tested in both Slot 2 and Slot 1, `5gnr` and `lte`), MPSS did not send `0x0020` on `0x302`, and `WDS Start Network` (`profile=2`) failed after ~12–13 s with `error 14` (`CALL_FAILED`), verbose reason `0x09/0x01` (`QMI_WDS_VERBOSE_CALL_END_REASON_IPV6_PREFIX_UNAVAILABLE`). The exact same SIM registers VoLTE/VoNR normally on Android.
- **Modem Diag on mainline `7.3.6-diting`**: No `/dev/diag*` (`diagchar` absent), MPSS `4080000.remoteproc:glink-edge` only exposes `DATA1`–`DATA4`, `DATA11`, `DS`, `IPCRTR`, `LOOPBACK_CTL_MPSS`, `modem_apps`, `SSM_RTR_MODEM_APPS`, `rpmsg_ctrl.0.0`, and `qrtr-lookup` has no `DIAG_SERVICE_ID` (`4097` / `0x1001`).

---

## 2. Rooted Android (`OS3.0.3.0.VLFCNXM_15.0`) Reference Findings (2026-12-03)

All captures below were recorded on the same hardware and the second China Telecom SIM (`89860321760202533123`).

### 2.1 EFS real values & `diting-efs.py` fix
- Probing Xiaomi EFS service `0xFFE4` (`msg 0x02`, `cmd 4`) on rooted Android showed `TLV 0x10` has a **20-byte header** (`[0..3]=cmd`, `[4..7]=total`, `[8..11]=chunk`, `[12..19]=8 zero bytes`) before file payload (`data[20:]`).
- `tools/ims/diting-efs.py` previously sliced `data[12:]` (reading header `0x00` as payload) and has been fixed to `data[20:]`.
- True values on working Android:
  - `/nv/item_files/ims/IMS_enable` = **`0x01`**
  - `/nv/item_files/ims/ims_operation_mode` = **`0x02`**

### 2.2 VoLTE/VoNR Registration Sequence (QMI + MPSS SIP)
Captured via `strace` on `imsdaemon`, `qcrilNrd`, `netmgrd`, `cnd`, `ims_rtp_daemon` + `diag_mdlog` (`/vendor/etc/modem/Diag.cfg`) during airplane-mode re-attach (`device-data/volte-capture-20261203/`):

1. **Startup IMSS enablement (`imsdaemon`)**:
   - Sends `QMI_IMSS` (`0x12`) `0x008F` (`settingsId: 143`, `key: 414`, `value: 1`) with `volte_enabled=1`, `videotelephony_enabled=1`, `mobile_data_enabled=1`, `ims_service_enabled=1`, `ut_enabled=1`, `sms_enabled=1`, `call_mode_preference=1`.
2. **User-Agent on re-attach (`qcrilNrd`)**:
   - Sends `QMI_IMSS` (`0x12`) `0x0089` (`SET_USER_AGENT` = `"Xiaomi_Redmi K50 Ultra_OS3.0.3.0.VLFCNXM"`).
3. **`IMSDCM` (`0x302`) `0x0020` + `WDS` (`0x01`)**:
   - MPSS (`port=87`) sends `0x302` `REQ 0x0020` (`APN="IMS"`, `profile=0xffff0002`, `ip_family=1`); `imsdaemon` replies `RSP 0x0020` (`pdp_id=21`).
   - `imsdaemon` binds `WDS` via `0x00A2` (`ep_type=4`, `iface=1`, `mux_id=2`, onto pre-created/up `rmnet_data1`), `0x00AF` (`sub=1`), `0x004D`/`0x00B0`, and calls `WDS 0x0020` (`START_NETWORK_INTERFACE`) with `0x19=06 0x31=02 0x32=ff 0x35=01` (`XTENDED_TECH_PREF=1`), receiving `240e:57c:…` in 13 ms.
   - `imsdaemon` sends `IND 0x0020` (`result=0`, `pdp_id=21`, `ip_family=1`, ASCII IPv6) **without** sending `0x0024` (`Address Change`).
4. **IMSA Registration & MPSS SIP**:
   - 8 ms after `IND 0x0020`, MPSS sends `IMSA` (`0x21`) `0x0026` (`PDP_STATUS=1`) and `0x0023` (`REGISTERING`).
   - Inside MPSS (`.qmdl` + `.qdb`): `REGISTER sip:ims.mnc011.mcc460.3gppnetwork.org` → `SIP/2.0 401 Unauthorized` (`AKAv1-MD5`, `Security-Server: ipsec-3gpp`) → `REGISTER` (`Authorization`, `Security-Verify`, `User-Agent`, `Expires: 600000`) → `SIP/2.0 200 OK` (`expires=3600`, `P-Associated-URI: <sip:+86…@gd.ims.mnc011.mcc460.3gppnetwork.org>`) → `SUBSCRIBE` / `200 OK` / `NOTIFY`.
   - 0.85 s after `IND 0x0020`, `IMSA 0x0023` reports `REGISTERED`.

### 2.3 VoLTE Call & SMS Sequence
Captured during a live `10000` VoLTE call and `10001` SMS round-trip (`device-data/volte-call-sms-20261203/`):

- **VoLTE Dial / Connect / End**:
  - `qcrilNrd` sends `QMI_VOICE` (`0x0009`) `0x0020` (`DIAL_CALL`, `0x01="10000"`, `0x10=00`, `0x16=01000000`, `0x18=0300000000000000`).
  - `ims_rtp_daemon` (`0x0028`) receives `REQ 0x0046` (`0x01=00 0x02=1500`) from `port=113` and replies `RSP 0x0046` (`result 0`).
  - `QMI_VOICE` `IND 0x002e` transitions to connected (`0x01=010103…`); hang-up sends `0x0021` (`END_CALL`, `0x01=01`).
  - ALSA PCM & mixer snapshots during Android session: `asound_pcm.txt`, `tinymix.txt`.
- **SMS (Send & Receive)**:
  - Uses `QMI_WMS` (`0x000a`): `0x0034` (`GET_SMSC_ADDRESS`) → `0x0020` (`RAW_SEND`, `0x13=01`) → `IND 0x0001` (`EVENT_REPORT_IND`) → `0x0037` (`SEND_ACK`).

### 2.4 Diag (`0x1001`) on Android vs. Mainline Linux
- Android `/sys/bus/rpmsg/devices/` exposes the exact same MPSS GLINK channels as mainline Linux and has no `/dev/diag*`.
- Yet Android QRTR `node=0` announces `svc=0x1001` (`4097`, `DIAG_SERVICE_ID`, `port=28`/`31`) alongside `/vendor/bin/diag-router` (which opens `/dev/mhi_1103_00.01.00_pipe_4` and QRTR).

---

## 3. Resolution & Verification on Debian 13 (2026-12-03)

Comparing Android's `strace` (`qmi_decoded.txt`) against `tools/ims/` uncovered two bugs and one WDS parameter difference:

1. **`diting-dcm.py` `address_info()` (`TLV 0x11` in `IND 0x0020`)**: Android sends `struct.pack("<IB", 1, len(text)) + text` (4-byte `ip_family`, **1-byte** string length, ASCII IPv6 without NUL padding). Previously `diting-dcm.py` sent `<II` + 40-byte NUL padding, causing MPSS to read `00 00 00` as an empty address and never start SIP `REGISTER`.
2. **`diting-imshelper.py` `WDS Start Network` (`0x0020`)**: Adding `0x004D` (`ip_family=6`) and `0x19=6, 0x31=2, 0x32=255, 0x35=1` (`XTENDED_TECH_PREF=1`) with `IFACE=1` (and omitting `0x0024` `Address Change`) fixes `IPV6_PREFIX_UNAVAILABLE` on the second SIM in 1 s.
3. **`diting-efs.py` 20-byte header**: Fixed `data[20:]`; Debian 13 already had `IMS_enable=0x01` and `ims_operation_mode=0x02`.

Verified on Debian 13 (`7.3.6-diting`, `5gnr`, `diting-nas-pref usage=voice service-domain=cs-ps`, `diting-imshelper.py 12`):
- **IMS Registration**: `diting-ims.py watch` transitioned `registering` → **`registered`** (`voice_service_status: available`, `sms_service_status: available`, `video_telephony_service_status: available`).
- **SMS**: `mmcli -m any --messaging-create-sms="text='102',number='10001'"` + `--send` succeeded (`/org/freedesktop/ModemManager1/SMS/0 (sent)`).
- **VoLTE/VoNR Call**: `mmcli -m any --voice-create-call='number=10000'` reached **`state: active`** and hung up cleanly via `mmcli --hangup`.

### Call Audio Path & Remaining Work (2026-12-03)
- **Incoming SMS & Ringing**: Verified on Debian 13.
- **Persistent Service**: Packaged `diting-ims.service` (`diting-dcm.py` + `diting-imshelper.py`) in `ubuntu-diting/packages/device-xiaomi-diting/` with `take_down()` `0x0021` `wait=3` + error handling so service stop doesn't hang if MPSS is unresponsive.
- **Call Audio (`diting-voice-call` / `diting-voice-pcm`)**: Fixed four missing pieces on `7.3.6-diting`:
  1. `diting-audiopd.service`: Changed `ExecStart=/usr/sbin/adsprpcd audiopd` → `/usr/sbin/adsprpcd audiopd adsp` (so `fluence_ef_module_fvxi.so.1` / `fluence_nn_module_fvxi.so.1` load on demand; `diting-rootpd.service` masked on phone during testing so it doesn't claim the single `/dev/fastrpc-adsp` session).
  2. `kernel/patches/0233-ASoC-qcom-q6apm-populate-dais_dev-and-dais_sid-for-c.patch`: Restored `apm->dais_dev` and `apm->dais_sid` in `q6apm_register_audio()` (dropped during `0225` port), fixing `-ENODEV` (`-19`) in `q6apm_graph_register_cal()`.
  3. `kernel/patches/0234-ASoC-qcom-q6apm-Open-voice-links-when-the-playback-d.patch`: Ported `0049` (`q6apm_graph_open_peer_links()` called from `q6apm_lpass_dai_prepare()`).
  4. `kernel/patches/0235-ASoC-qcom-topology-Allow-a-container-in-several-sub-.patch`: Ported `0050` (per-subgraph container copies so voice renderer shares speaker endpoint container).
  - Verified on phone with `mmcli` `10000` call: `diting-voice-pcm: rx hw:0,2 tx hw:0,3 running` and `diting-voice-pcm: closed` cleanly with zero `qcom-apm`/`q6apm-dai` errors in `dmesg`. (Audible two-way voice in live call still to be confirmed by user.)
- **Modem Shutdown / Reboot Hang**: Observed `4080000.remoteproc:glink-edge: intent request timed out` blocking `tqftpserv`/`qmi-proxy` in `TASK_UNINTERRUPTIBLE` (`do_exit -> qrtr_port_remove -> __qcom_glink_send`, 10 s per packet) during `systemd-shutdown`. Added `TimeoutStopSec=5s` drop-ins on phone for `rmtfs`, `tqftpserv`, `iio-sensor-proxy`; `sync && reboot -f` bypasses `systemd-shutdown`, while a kernel fix in `qcom_glink_native.c` (`PF_EXITING` / `SYSTEM_HALT` abort) is still needed for clean normal `reboot`.

---

## 4. Tools & Saved Artifacts

| Path | Purpose |
|---|---|
| `tools/ims/diting-imshelper.py` | Hosts `0x302` (`IMSDCM`), brings up `IMS` PDN (`profile=2`), creates `ims<mux>` |
| `tools/ims/diting-ims.py` | Queries/watches `IMSA` (`0x21`) and `IMSS` (`0x12`) via `libqmi` |
| `tools/ims/diting-efs.py` | Reads modem EFS via `0xFFE4` (fixed 20-byte header offset) |
| `tools/ims/diting-pdc.py` | Queries/manages carrier MBN configs (`0x24`) |
| `device-data/volte-capture-20261203/` | Android VoLTE registration capture (`qmi_strace.log`, `qmi_decoded.txt`, `diag/*.qmdl` + `.qdb`, `sip_extracted.txt`, `logcat_all.log`) |
| `device-data/volte-call-sms-20261203/` | Android `10000` call + `10001` SMS capture (`qmi_strace.log`, `qmi_decoded.txt`, `logcat_all.log`, `asound_pcm.txt`, `tinymix.txt`) |
