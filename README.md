# OpenWrt on the UniFi Express (UX)

Runs OpenWrt on Ubiquiti's UniFi Express and turns it into a small travel router. You do not need to open the
case or connect a serial cable, and stock firmware stays installed as a fallback.

> **Tested on one unit.** This changes how your router boots. The bootloader, calibration and stock
> system are not modified, but you can still end up with a router that does not start. Make the backup first.
> This project is not affiliated with Ubiquiti or OpenWrt.

| | |
|---|---|
| Works | 2.4 and 5 GHz Wi-Fi, LAN, WAN, Qualcomm's network accelerator (NSS), the 160x80 screen, WireGuard, saved settings, automatic fallback |
| Speed | 600 Mbps down and 827 up on a phone over 5 GHz, about 950 by cable, with the processor mostly under 15% busy |
| WireGuard | About 180 Mbps by cable. The accelerator cannot carry it, so the processor does |
| Longest run | 16 hours 40 minutes, no crashes. Also three cold starts, and a start with no cables |
| Not used | The LED controller in stock's device tree |
| Not tested | Other hardware revisions, real hotel login pages, U-Boot's network recovery, clearing settings with the reset button |

<p align="center"><img src="docs/screen.png" width="492" alt="The router's screen: a QR code to join the Wi-Fi, connection speed, VPN status, and temperature"></p>

## What you get

- **A travel page** for your phone: join a hotel's Wi-Fi, open its login page, switch between saved WireGuard
  VPNs, change your network's name and address, and update the router. LuCI is there for everything else.
- **The screen** shows a QR code to join your Wi-Fi, the connection and its speed, the VPN, and the temperature.
- **Three chances to boot:** the current image twice, then a backup image, then stock.

<p align="center">
  <img src="docs/page-phone.png" height="420" alt="The travel page on a phone, in dark mode">
  <img src="docs/page-desktop.png" height="420" alt="The travel page on a computer, in light mode">
</p>

Pictures are rendered by the project's own code, with made-up networks.

## Install

You need an arm64 computer (such as an Apple silicon Mac) with Docker, `jq`, `python3` and an SSH key, connected by
cable to the router's **LAN** port. On stock, turn on SSH in the console settings and install your key with
`ssh-copy-id`. Leave stock's firmware as it is: an update could change the bootloader.

Below, `192.168.1.1` is the router on stock. Set `UX_STOCK` if yours has another address.

```bash
cp config.example.env config.env        # Wi-Fi name, password, country, SSH key
./backup.sh root@192.168.1.1            # keep this folder safe: calibration cannot be downloaded again
./fetch.sh                              # kernel with the accelerator, sources, fonts, QR library
./get_stock_firmware.sh root@192.168.1.1
./fetch_luci.sh                         # LuCI and WireGuard packages
screen/build.sh
./pack.sh                               # build/openwrt.itb
./test_overlay.sh                       # checks the image in a container
./deploy.sh                             # boots it ONCE; the next restart is stock again
```

**Check the way back before you make it permanent.** Hold reset for about 5 seconds while plugging in the power:
stock should start. Then run `./deploy.sh` to get OpenWrt again, and once more to install it on the large partition.
When you are happy with it:

```bash
ssh root@10.213.87.1 ux-boot default on
```

Then open `http://10.213.87.1`. The user is `root` and **there is no password at first**: set one in LuCI, under
System, Administration.

Do not share your `build/openwrt.itb`. It contains Ubiquiti's tuning files, your public key and your Wi-Fi password.

## Update

Upload a new `build/openwrt.itb` on the travel page, under System, or run `./deploy.sh`. Do not use LuCI's "Flash new
firmware image". There are no automatic security updates: rebuild from time to time.

`fetch.sh` takes the latest release of kuncy7's build, or another one with `TAG=ipq50xx-2026.12.31 ./fetch.sh`. Only
the newest releases stay online, so keep your `dl` and `build` folders if you want to rebuild the same version.

## Without the accelerator

The [`official-kernel`](../../tree/official-kernel) branch uses OpenWrt's own snapshot and none of the NSS parts. It reaches about
350 Mbps down and 530 up over 5 GHz with the processor fully busy. Use it if you prefer to depend only on OpenWrt, or if
the NSS build stops being maintained. It makes a good backup image: run it, press "Make current the backup" on the
travel page, then install this one. The two keep separate settings.

## Go back to stock

- **Once:** hold reset for about 5 seconds while plugging in the power.
- **For good:** `ux-boot default off`, then restart. Our files are `/openwrt` on eMMC partition 5 and
  `openwrt.itb` on partition 1.

## How it works

The kernel and root filesystem come ready-made from [kuncy7/openwrt-nss-edma](https://github.com/kuncy7/openwrt-nss-edma),
a build of OpenWrt that runs Qualcomm's NSS firmware on the IPQ5018. This project adds the device's tree (`dts/`) and an
extra ramdisk (`overlay/`). The image always runs from RAM.

- **The accelerator** forwards routed traffic and runs both radios' data path. The two network ports are plain ports with no
  switch, like the Linksys MX6200, and `overlay/etc/uci-defaults/94-ux-nss` says so. The NSS firmware is closed source.
- **Starting without cables.** The service that starts the accelerator gave up when no port had a link, and left Wi-Fi on
  the processor until the next restart. `patches/nss-dwmac-up.patch` lets it go on.
- **VPN.** The accelerator's connection manager slows WireGuard down, from about 180 to 53 Mbps in
  repeated alternating tests, so it is paused while the VPN is up.
- **Signed images.** U-Boot checks signatures against a key in its own device tree. The boot command removes that
  key from memory with `fdt rm /signature`. Nothing in the NOR flash changes except U-Boot's settings.
- **5 GHz.** Ubiquiti's tuning file sets byte `0x45c`, which turns on polarization diversity, but leaves the antenna
  map at `0x460` empty. Current ath11k firmware asserts on that (`ANTENNACHAIN_AXIS_Z` in `phyrf_bdf.c`).
  Clearing the byte in both the tuning file and the RAM copy of the calibration fixes it, and the power tables stay
  as they are.
- **Settings** live on eMMC partition 5, which stock hardly uses, as an overlay over the RAM image.
- **Screen.** An ST7735 on SPI, driven from user space by `screen/ux-screen.c`.
- **No clock battery.** `ux-clock` gets the time outside the VPN. Otherwise WireGuard servers refuse the router
  after a power cut, because its handshake looks older than the last one.

| File | Purpose |
|---|---|
| `overlay/usr/sbin/ux-boot` | Installs images and decides what U-Boot starts |
| `overlay/usr/share/rpcd/ucode/ux-travel.uc` | Backend of the travel page |
| `overlay/www/index.html` | The travel page. `python3 test/mock.py` serves it without a router |
| `bdf_patch.py`, `board2.py` | The 5 GHz fix, and wrapping the tuning files for ath11k |
| `test/leak.sh` | Checks a running router for leaked connections |

## Credits and license

The accelerator is the work of [kuncy7](https://github.com/kuncy7/openwrt-nss-edma), Julius Bairaktaris, George Moussalem and the
others named in their README. Without their port to the IPQ5018 this router would be about half as fast.

The [UniFi 6 Pro port](https://github.com/openwrt/openwrt/pull/26556) showed the signature workaround, and the
[forum thread](https://forum.openwrt.org/t/openwrt-support-for-the-unifi-express-ux-uxg-lite/215265) collected
the first hardware details. The build also downloads Nayuki's QR code generator (MIT) and the Linux console fonts.

GPL-2.0-or-later, except the device tree, which is also available under MIT. See `LICENSE`.
