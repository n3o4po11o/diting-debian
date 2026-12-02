# ksystemstats-adreno-gpu

Ported from `wkai343/liuqin-linux-kit` (`device/ksystemstats/`, commits `26c83aa`, `02d48e1`, `6a26514`) and adapted for Debian 13 (trixie) `ksystemstats` `6.3.4-1` and `plasma-systemmonitor` `6.3.6-1`.

## What it does

- Discovers Adreno platform GPUs via `/sys/bus/platform/devices/*/of_node/compatible` (`qcom,adreno*`) and reads `gpu_busy_percent` and `devfreq/*/cur_freq`.
- Publishes `gpu/all/usage`, `gpu/gpu0/name` (`Adreno 730.1`), `gpu/gpu0/usage`, and `gpu/gpu0/coreFrequency` (MHz) without fabricating dedicated VRAM, temperature, or power sensors (`AllGpus` skips `totalVram`/`usedVram` when no GPU provides them).
- Installs `ksystemstats_plugin_gpu.so` into `/usr/lib/aarch64-linux-gnu/diting/qt6/plugins/ksystemstats/` with a systemd user drop-in (`/usr/lib/systemd/user/plasma-ksystemstats.service.d/50-diting-gpu.conf`) setting `QT_PLUGIN_PATH`, leaving the distribution `ksystemstats` package untouched.
- Installs `/usr/local/share/plasma-systemmonitor/overview.page` and `history.page` so Plasma 6.3 System Monitor shows the GPU card on Overview and Usage/Frequency charts on History out of the box.

## Build

```bash
make ksystemstats-gpu
```

Produces `output/debs/ksystemstats-adreno-gpu_6.3.4-1+diting2_arm64.deb`.

## License

- `AdrenoSysfs.h`, `LinuxAdrenoGpu.h`, `LinuxAdrenoGpu.cpp`: `GPL-2.0-only OR GPL-3.0-only`
- `50-diting-gpu.conf`: `MIT`
- Upstream `ksystemstats` patches/pages retain their upstream SPDX headers.
