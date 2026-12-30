# Aliyun AP8220 固件

本仓库为 Aliyun AP8220（Qualcomm IPQ807x）构建带 Wi‑Fi 的固件。两条构建线使用同一块板子的 **128 MiB NAND / 单 `rootfs` UBI** 布局。

| 构建线 | 固件底座 | 内核 | 状态 |
| --- | --- | --- | --- |
| `main` | VIKINGYFY/immortalwrt `owrt`，提交 `b53e8d04d` | Linux 6.18.68 | 已在本机确认可启动 |
| `experimental/ap8220-7.3` | JuliusBairaktaris/openwrt-ppe-nss `ppe-nss`，提交 `964f56de` | Linux 7.3.11 | 实验版，ART 修复已在实机验证 |

## 功能和分区

- 两条构建线都包含来自 `Chiloy/ZWRT` 的 ZMesh Agent、ZMesh LuCI 管理页、`fwupdate` 和 `luci-app-fwupdate`。ZMesh 默认采用 Agent 和有线回程，随固件提供 `zmesh-backhaul` 以支持 802.11s 无线回程。
- 唯一 LuCI 主题是 Carbon。固件排除了 HomeProxy、NATMap、UPnP IGD/PCP、SMB 网络共享、超级网络唤醒和 Gecoos AC。
- 实验版沿用 Julius 的 EDMA/PPE 和 ath11k/NSS 驱动，默认打开软件及硬件流量卸载。NSS 默认选择支持 802.11s 的 11.4 固件。在 AP8220 上，固件从 `0:art` 的 `0x1000` 偏移读取 128 KiB 原始无线校准数据。实机已验证双频 AP 可启动。NSS 11.4 和 12.5 都曾在设备运行中崩溃。实验版加入 ath11k 的同一 PHY 重复客户端保护，仍需实机验证加速稳定性和 802.11s 回程。当前如需优先恢复无线，可在 `/etc/config/nss-wifi` 将 `offload` 设为 `0` 后重启，PPE 配置独立。
- 实验版保留 Julius 的其他板级配置，并移植 VIKINGYFY 的 SMEM 分区解析。SPI NOR 使用 Flash ID 0，NAND 使用 Flash ID 1。当前设备的 U‑Boot 传入 `ubi.mtd=rootfs`，系统升级脚本只接受 128 MiB 的 `rootfs`。旧的 split NAND 镜像只提供 `rootfs1` 和 `rootfs2`，刷到这台设备会遇到根分区挂载错误。

## 下载和验证

打开本仓库的 **Actions → Aliyun AP8220 firmware**，打开对应分支的成功运行并下载 Artifacts。日用版产物名为 `aliyun-ap8220-firmware`，实验版为 `aliyun-ap8220-7.3-firmware`。压缩包包含 TFTP 内存启动用的 `aliyun_ap8220-initramfs.itb`、带版本号的 `sysupgrade.bin` 和 SHA‑256 校验文件、软件包清单及相关 APK。

实验版需要先通过 TFTP 验证。在串口中断 U‑Boot，将 `aliyun_ap8220-initramfs.itb` 放入 TFTP 根目录，在 U‑Boot 执行下面命令。内存启动不会写 NAND。

```text
tftpboot aliyun_ap8220-initramfs.itb
bootm
```

进系统后执行 `cat /proc/mtd`。预期有一个 `08000000` 大小、名称为 `rootfs` 的 MTD 分区。随后检查两个网口、2.4 GHz 和 5 GHz Wi‑Fi、ZMesh 回程，并用实际流量确认 PPE 和 NSS 卸载计数有变化。刷机前保存旧固件和配置，使用同一次构建的 `sysupgrade.bin`，先执行 `sysupgrade -T` 检查镜像。跨底座测试建议从干净配置启动，`sysupgrade -n` 会丢弃旧配置。

每次构建从 [ZWRT 上游 `next`](https://github.com/fxfall/ZWRT/tree/next) 获取 ZMesh 和 fwupdate，产物里的 `build-sources.txt` 记录各源码提交。7.3 实验版通过镜像检查后发布到本仓库的 Releases，fwupdate 可按版本号和摘要检测更新。开启自动检查可在 LuCI 的固件更新设置中配置。6.18 日用版仍可在 Actions 手动构建和下载。
