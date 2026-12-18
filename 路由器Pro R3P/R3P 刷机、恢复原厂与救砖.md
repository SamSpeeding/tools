# 小米路由器 Pro（R3P）刷 Padavan、恢复原厂与救砖

先看机身铭牌，确认型号是 **R3P**。准备网线、Mac（需要时加 USB 网卡）和 FAT32 U 盘。电脑直连路由器 LAN 口，写入和重启期间保持供电。

- **原厂系统首次刷机**，确认 NAND 兼容后优先用 **PB‑BOOT + 普通版 Padavan**。从第 1 步开始，开启 SSH、备份、安装 PB‑BOOT，再刷 Padavan。
- **已经在用 Padavan**，先在系统管理里导出设置，记下当前管理地址和 WAN 配置。沿用现有引导和固件布局，直接到第 4 步。PB‑BOOT 对应普通版 `.trx`，Breed 对应 `-breed` 版 `.trx`。
- **已有 Breed 或 PB‑BOOT，但还没装 Padavan**，准备对应的 `.trx`，直接到第 4 步。
- **要刷回小米系统**，从第 6 节选当前引导对应的恢复方法。**已经无法启动**，从第 7 节按还能进入的界面判断。

## 文件下载和离线留存

桌面资料夹 `路由器Pro R3P` 按 `原厂固件`、`引导程序`、`Padavan`、`恢复资料` 分类。下面的链接可以用来补档。有本地文件时，从资料夹根目录运行 `shasum -a 256 -c SHA256SUMS.txt` 核对。

| 用途 | 文件或下载入口 |
| --- | --- |
| 原厂固件 | [开发版 2.13.65](https://bigota.miwifi.com/xiaoqiang/rom/r3p/miwifi_r3p_firmware_daddf_2.13.65.bin) · [开发版 2.13.68](https://bigota.miwifi.com/xiaoqiang/rom/r3p/miwifi_r3p_firmware_77d64_2.13.68.bin) · [稳定版 2.16.29](https://bigota.miwifi.com/xiaoqiang/rom/r3p/miwifi_r3p_firmware_f5d80_2.16.29.bin) · [稳定版 2.16.31](https://bigota.miwifi.com/xiaoqiang/rom/r3p/miwifi_r3p_firmware_22ae2_2.16.31.bin) |
| SSH 解锁 | [小米官方 SSH 入口](https://d.miwifi.com/rom/ssh)，登录后按绑定的路由器获取 `miwifi_ssh.bin` 和 root 密码。 |
| PB‑BOOT 路线（首次刷机优先） | [R3P 的 PB‑BOOT `.img`](https://downloads.pangubox.com:63443/pb-boot/19.03.17/pb-boot-xiaomi_r3p-20190317-61b6d33.img) + [Padavan 普通版 `MI-R3P_3.4.3.9-099.trx`](https://opt.cn2qq.com/padavan/MI-R3P_3.4.3.9-099.trx)。 |
| Breed 路线 | `breed-mt7621-xiaomi-r3g-r3p.bin` + [Padavan Breed 版 `MI-R3P-breed_3.4.3.9-099.trx`](https://opt.cn2qq.com/padavan/MI-R3P-breed_3.4.3.9-099.trx)。[RedLeaves 恩山原帖](https://www.right.com.cn/forum/thread-3208008-1-1.html) · [Breed 文件镜像](https://pan.powersee.top/%E2%AD%90%E8%B7%AF%E7%94%B1%E5%99%A8/%E5%B0%8F%E7%B1%B3%E8%B7%AF%E7%94%B1%E5%99%A8Pro/) |
| 恢复原厂内核 | `恢复资料/原厂内核/kernel0.bin` 是 4 MiB 的早期原厂内核参考镜像。优先用刷机前从本机备份的 `kernel0.bin`。[归档直链](https://downloads.pangubox.com:63443/%E5%88%B7%E6%9C%BA%E8%AF%B4%E6%98%8E/%E5%B0%8F%E7%B1%B3%E8%B7%AF%E7%94%B1%E5%99%A8Pro/xiaomi-pro/kernel0.bin) |
| 老批次 ESMT 恢复包 | [带原厂引导的 2.10.41 `_all_` 包](https://bigota.miwifi.com/xiaoqiang/rom/r3p/miwifi_r3p_all_75bd9_2.10.41.bin)，只供已确认兼容的早期 ESMT R3P 使用。 |
| 串口内存启动 | `恢复资料/串口 TFTP` 内的 R3P OpenWrt 24.10.4 initramfs，串口通过 TFTP 加载。[镜像直链](https://downloads.openwrt.org/releases/24.10.4/targets/ramips/mt7621/openwrt-24.10.4-ramips-mt7621-xiaomi_mi-router-3-pro-initramfs-kernel.bin) · [发布校验表](https://downloads.openwrt.org/releases/24.10.4/targets/ramips/mt7621/sha256sums) |
| SPI 硬件救砖 | `恢复资料/SPI 硬件救砖` 内有 SPI 引导、NAND 引导和主板图。[SPI 引导](https://downloads.pangubox.com:63443/%E5%88%B7%E6%9C%BA%E8%AF%B4%E6%98%8E/%E5%B0%8F%E7%B1%B3%E8%B7%AF%E7%94%B1%E5%99%A8Pro/pb-boot-r3p-spi.bin) · [同批 NAND 引导](https://downloads.pangubox.com:63443/%E5%88%B7%E6%9C%BA%E8%AF%B4%E6%98%8E/%E5%B0%8F%E7%B1%B3%E8%B7%AF%E7%94%B1%E5%99%A8Pro/pb-boot-nand-r3p.img) · [主板图](https://downloads.pangubox.com:63443/%E5%88%B7%E6%9C%BA%E8%AF%B4%E6%98%8E/%E5%B0%8F%E7%B1%B3%E8%B7%AF%E7%94%B1%E5%99%A8Pro/%E6%95%91%E7%A0%96/) |

Padavan 优先从发布目录下载，用 Mac 的 `md5 文件名` 对照同目录的 `MD5.txt`。镜像中有一份文件名相同的旧 Breed 版 `.trx`，两份文件的校验值不同。`MI-R3P-spi` 对应 SPI 改造机，原装 NAND 机按上表选。 [Padavan 发布目录](https://opt.cn2qq.com/padavan/) · [MD5 校验表](https://opt.cn2qq.com/padavan/MD5.txt)

上表 PB‑BOOT `.img` 的 SHA‑256 为 `bffd2cba6b98c48c83068f838a3ef6212acd7f2655f7d5386d145802ac0745bc`。下载后可用 `shasum -a 256 pb-boot-xiaomi_r3p-20190317-61b6d33.img` 核对。

## 1. 原厂系统开启 SSH

1. 如果当前原厂系统已经能用 root 登录 SSH，直接去备份。否则打开 `http://192.168.31.1`，在「常用设置 → 系统状态 → 手动更新」上传 R3P 开发版 `2.13.65`，等路由器自行重启。遇到固件兼容性提示或后台拒绝更新时，先核对设备批次与可用的开发版。
2. 让路由器接入互联网，用小米 WiFi App 把它绑定到自己的小米账号。打开官方 SSH 入口，记录设备对应的 root 密码，下载 `miwifi_ssh.bin`。如果入口无法提供设备对应的文件，停在这一步。
3. 将 `miwifi_ssh.bin` 放到 FAT32 U 盘根目录。路由器断电，插入 U 盘，按住 Reset 再通电，等指示灯开始黄闪后松手。等路由器自行重启后，在 Mac 终端登录。

```bash
ssh root@192.168.31.1
```

如果 Mac 提示服务器只提供 `ssh-rsa` 主机密钥，可在这条 SSH 命令里加 `-o HostKeyAlgorithms=+ssh-rsa`。 [R3P 的原厂解锁流程](https://openwrt.org/toh/xiaomi/mi_router_3_pro)

## 2. 检查 NAND 并备份

SSH 登录后运行以下命令，确认闪存型号、坏块记录、分区名和 U 盘挂载路径。R3P 常见的厂商 ID 有 `0xc8`（ESMT）和 `0x2c`（Micron）。有坏块、I/O 错误，或无法确认所选引导适配该闪存时，先停在这一步。 [R3P NAND 与恢复说明](https://www.right.com.cn/forum/thread-706545-1-1.html)

```sh
dmesg | grep -Ei 'NAND|Manufacturer ID|bad (erase)?block|uncorrectable|I/O error'
cat /proc/mtd
df -h
```

在路由器的 SSH 终端执行下面的备份。先把 `usb` 改成 `df -h` 显示的 U 盘路径。脚本按分区名查设备号，逐个核对备份字节数，完成后把整个目录复制一份到 Mac。

```sh
(
  set -e
  usb=/extdisks/sda1
  mount | grep -F " on $usb " >/dev/null
  out="$usb/r3p-backup-$(date +%Y%m%d-%H%M%S)"
  mkdir "$out"
  cat /proc/mtd > "$out/mtd.txt"
  for part in ALL Bootloader Config Bdata Factory kernel0 kernel1 rootfs0 rootfs1; do
    set -- $(awk -v name="\"$part\"" '$4 == name {sub(/:$/, "", $1); print $1, $2; exit}' /proc/mtd)
    [ "$#" -eq 2 ] || { echo "缺少分区 $part" >&2; exit 1; }
    dd if="/dev/$1" of="$out/$part.bin" bs=131072
    [ "$(wc -c < "$out/$part.bin")" -eq "$((0x$2))" ] || exit 1
  done
  sync
  ls -lh "$out"
)
```

`Factory` 存有本机的无线校准数据。把原厂状态下备份的 `Bootloader.bin`、`kernel0.bin`、`Factory.bin`、`Bdata.bin`、`Config.bin` 和 `mtd.txt` 一起保存，标记设备和 NAND 批次。已刷机后再备份，`Bootloader.bin` 就是当时正在用的引导。这里得到的是通过 MTD 读出的数据，编程器恢复还要确认 NAND 的 OOB、ECC 和坏块布局。 [R3P 分区备份说明](https://blog.lansoo.com/posts/34692) · [Padavan 的 EEPROM 说明](https://github.com/hanwckf/scut_padavan_guide/blob/master/guide.md#如何备份eeprom-eeprom丢失了怎么办)

## 3. 原厂首次安装 PB‑BOOT

确认备份已复制到 Mac。在 Mac 终端进入 PB‑BOOT 镜像所在目录，核对 SHA‑256 后上传。

```bash
image=pb-boot-xiaomi_r3p-20190317-61b6d33.img
shasum -a 256 "$image"
scp -O "$image" root@192.168.31.1:/tmp/
```

如果 `scp` 同样报 `ssh-rsa`，加上和登录时相同的 `-o HostKeyAlgorithms=+ssh-rsa`。

回到路由器的 SSH 终端，用同一个文件名设置 `image`，核对 SHA‑256 与 Mac 一致。若旧固件只提供 `md5sum`，用它对照 Mac 的 `md5 -q "$image"`。确认 `/proc/mtd` 有名为 `Bootloader` 的分区、文件大小小于该分区，并用 `mtd` 查看帮助，确认当前工具提供 `write` 和 `verify`。核对完成后执行写入。校验成功才重启，遇到错误先保留终端输出。

```sh
image=pb-boot-xiaomi_r3p-20190317-61b6d33.img
sha256sum "/tmp/$image"
cat /proc/mtd
wc -c < "/tmp/$image"
mtd
```

```sh
mtd write "/tmp/$image" Bootloader && mtd verify "/tmp/$image" Bootloader && reboot
```

如果确认要从原厂安装 R3P 改版 Breed，先确认它适配本机 NAND，再把 Mac 和路由器两段命令里的 `image` 都改为 `breed-mt7621-xiaomi-r3g-r3p.bin`。下一步选择 Breed 的固件和分区。

## 4. 进入恢复页并刷 Padavan

如果刚装好引导，先等路由器重启完成。电脑只接路由器 LAN 口，关闭 Wi‑Fi，暂时拔掉路由器的 WAN 网线。路由器断电后按住 Reset，再通电，等恢复模式的指示灯闪烁后松开。用浏览器打开 `http://192.168.1.1`。如果电脑没有拿到地址，将有线网卡临时设为 `192.168.1.2`，子网掩码 `255.255.255.0`。根据恢复页标题确认当前引导，再选择下面的固件。 [引导恢复页进入方法](https://github.com/hanwckf/scut_padavan_guide/blob/master/guide.md)

### PB‑BOOT

在网页的固件升级处上传 **`MI-R3P_3.4.3.9-099.trx`**，确认写入并等它重启。这套普通版布局使用 `kernel0`。 [R3P 普通版编译配置](https://github.com/hanwckf/rt-n56u/blob/master/trunk/configs/templates/MI-R3P.config)

### Breed

1. 打开「环境变量编辑」。首次安装本文的 Breed 版 Padavan 时，将 `autoboot.command` 设为 `boot flash 0x600000`，保存。已有 Padavan 时，先核对当前启动命令和分区布局，确认对应分区 2 后沿用现有设置。
2. 打开「固件更新」，在固件栏上传 **`MI-R3P-breed_3.4.3.9-099.trx`**，选**分区 2**。确认后等写入完成并重启。

这个版本从 `kernel1`（`0x600000`）启动。若刷完又回到 Breed，先核对这两个设置和 `.trx` 文件名。 [R3P Breed 编译配置](https://github.com/hanwckf/rt-n56u/blob/master/trunk/configs/templates/MI-R3P-breed.config) · [R3P Breed 页面操作](https://blog.lansoo.com/posts/34692)

## 5. 首次登录与验证

1. 将 Mac 的有线网卡改回 DHCP，重新插拔网线或续租。H 大固件的默认管理地址是 `http://192.168.123.1`，账号和密码均为 `admin`。如果升级时保留了设置，先试旧地址和旧密码，也可以在 Mac 网络详情里看 DHCP 分配的「路由器」地址。 [Padavan 发布说明](https://github.com/00575/padavan#readme)
2. 更改管理密码，配置 WAN 和无线，再接回 WAN 网线。确认后台版本正确、有线能上网、2.4 GHz 和 5 GHz 都能连接。更新后需要导入备份时，先确认新版本支持该备份格式。

## 6. 恢复小米原厂系统

U 盘恢复由小米的原厂 `kernel0` 触发。`kernel0.bin` 是内核镜像，写入目标是 `kernel0`（起始地址 `0x200000`）。`Bootloader.bin` 是引导，写入目标是 `Bootloader`。刷回小米系统和换回原厂引导是两个阶段，完成第一阶段后先验证能进小米后台。

### 准备恢复 U 盘

1. 备份当前配置。用单分区 FAT32 U 盘，把**适配本机 NAND 的 R3P 原厂 ROM**复制到根目录，并把副本改名为 `miwifi.bin`。
2. 如果原厂引导还在，或者只需要恢复系统，可以选兼容的稳定版，例如资料夹里的 `2.16.31`。如果还要从恢复后的系统用 SSH 写回原厂引导，先选本机已确认能开启 SSH 的开发版，并备好本机的 `miwifi_ssh.bin` 和 root 密码。
3. 如要换回原厂引导，再把**本机在原厂状态下保存的** `Bootloader.bin` 和 `mtd.txt` 备好。`miwifi.bin` 和 SSH 解锁包分开使用。

### 原厂 U‑Boot 仍在

1. 确认原厂 `kernel0` 仍可启动。关机插入 U 盘，按住 Reset 再通电，等黄灯闪烁后松手。如果设备仍在启动第三方固件，按第 7 节从串口选择原厂内核。
2. 等路由器写入并自行重启，预留约 10 分钟。蓝灯常亮后，电脑改回 DHCP，访问 `http://192.168.31.1` 检查小米后台和固件版本。
3. 如果红灯或没有读取 U 盘，先检查 FAT32、根目录文件名和型号，必要时换 U 盘。能进串口时，检查是否真的启动了原厂 `kernel0`。

### 当前引导是 PB‑BOOT 或 Breed

1. **PB‑BOOT** 通常从 `kernel0` 启动，普通版 Padavan 可能已经占用它。进 `http://192.168.1.1` 的 PB‑BOOT 恢复页，把本机的原厂 `kernel0.bin` 上传到固件栏，确认目标为 `kernel0`。如果页面拒绝镜像或目标不明确，改用第 7 节的串口内存系统恢复内核。
2. **Breed** 的分区 2 布局通常保留 `kernel0`。先确认原厂内核还在，记录现有 `autoboot.command`，再临时把它设为 `boot flash 0x200000`，让 Breed 启动分区 1。若原厂内核已被覆盖，先按第 7 节恢复 `kernel0`。启动失败时可以重新进入 Breed 恢复页，把变量改回原值。
3. 关机插入准备好的 U 盘，**松开 Reset 再上电**。等引导开始载入原厂内核后再按住 Reset。PB‑BOOT 上可先等约 5 秒，看到黄灯闪烁再松手。通电时按住 Reset 会先进入 PB‑BOOT 或 Breed 的网页恢复模式。有串口时以原厂内核的启动输出为准。
4. 等刷机完成并自行重启。连到小米后台 `http://192.168.31.1`，确认版本和无线正常。PB‑BOOT 过渡期间如果有线口不通，可先通过小米 Wi‑Fi 连接后台。

### 写回本机原厂引导

1. 确认已能进入恢复后的原厂开发版。用现有 root SSH 登录，或者按第 1 步重新用本机的 `miwifi_ssh.bin` 解锁。已有小米后台但还保留 PB‑BOOT 或 Breed 时，先把 SSH 跑通再继续。
2. 在 Mac 上对原厂 `Bootloader.bin` 计算 SHA‑256，将文件复制到 U 盘。登录路由器后用 `df -h` 确认挂载路径，用 `cat /proc/mtd` 核对当前 `Bootloader` 分区名和长度与原厂 `mtd.txt` 一致，再用 `sha256sum` 核对文件内容与 Mac 一致。确认 `mtd` 提供 `write` 和 `verify`。下例的 U 盘路径按实机修改。

```sh
boot_backup=/extdisks/sda1/Bootloader.bin
sha256sum "$boot_backup"
wc -c < "$boot_backup"
cat /proc/mtd
```

核对完再执行写入，校验成功后重启。

```sh
mtd write "$boot_backup" Bootloader && mtd verify "$boot_backup" Bootloader && reboot
```

重新进入 `192.168.31.1` 验证有线、无线和原厂系统启动。需要换稳定版时，通过小米后台的「系统状态 → 手动更新」上传适配本机的稳定版。

早期 **ESMT `0xc8`** 批次还有一条归档路线。确认板子兼容后，可在上面启动原厂 `kernel0` 的 U 盘步骤里使用 `miwifi_r3p_all_75bd9_2.10.41.bin`，它包含旧版原厂引导，会随系统一起写入。**Micron `0x2c` 用与本机匹配的新版原厂引导和 ROM**。缺本机引导备份又无法确认替代镜像兼容时，先保留当前可用的恢复入口。 [R3P 分批次还原记录](https://www.right.com.cn/forum/thread-706545-1-1.html) · [小米 U 盘恢复流程](https://www.mi.com/service/miwifi/miwifi3/update)

## 7. 救砖

| 还能进入什么 | 恢复方法 |
| --- | --- |
| `192.168.1.1` 的 PB‑BOOT 或 Breed | 用第 4 步重刷当前引导对应的 `.trx`，先恢复可用系统。 |
| 小米原厂恢复，Reset 触发黄灯闪烁 | 用第 6 节的 `miwifi.bin` U 盘恢复。 |
| 网页打不开，但串口还有引导菜单 | 用下文的 UART 和 TFTP，从内存启动恢复镜像。 |
| 供电和接线确认正常，仍进不了引导 | 对照板图检查 SPI 硬件救砖条件。 |

只有网页打不开时，先关闭 Mac 的 Wi‑Fi，用网线直连 R3P 的 LAN 口。手动设 `192.168.1.2/24`，拔掉 WAN，按第 4 步的时序重新进恢复页。重刷 Padavan 时沿用原来的引导、分区和对应固件。

### UART 接线和 Mac 的 TFTP

1. 准备 **3.3 V USB‑TTL**。断电接线，路由器 `TX` 接适配器 `RX`，`RX` 接 `TX`，`GND` 对 `GND`。路由器用自己的电源，串口适配器的 `VCC/3V3` 悬空。R3P 板边的串口有 `3V3/RX/GND/TX` 丝印，以实机为准。本地板图 `恢复资料/SPI 硬件救砖/板图/背面R3P.jpg` 可对照。
2. Mac 有线网卡改为 `192.168.1.3`，掩码 `255.255.255.0`，关闭 Wi‑Fi。用 `ls /dev/cu.*` 找到 USB 串口，再运行 `screen /dev/cu.usbserial-XXXX 115200`，将端口名换成实际值。串口参数是 `115200 8N1`。
3. 从资料夹根目录执行下列命令，将 R3P OpenWrt initramfs 放到 Mac 自带 TFTP 的目录。`test.bin` 是串口菜单可以直接使用的文件名。

```bash
sudo install -m 0644 '恢复资料/串口 TFTP/openwrt-24.10.4-ramips-mt7621-xiaomi_mi-router-3-pro-initramfs-kernel.bin' /private/tftpboot/test.bin
sudo launchctl load -F /System/Library/LaunchDaemons/tftp.plist
```

4. 路由器上电。原厂 U‑Boot 或 PB‑BOOT 菜单若有 **`1` 从 TFTP 加载到 SDRAM**，在倒计时内选它。路由器地址填 `192.168.1.1`，服务器填 `192.168.1.3`，文件填 `test.bin`。选择的是内存加载项，菜单标题和编号以串口实际显示为准。传输完成后等待内存系统启动。Breed 版本的命令和菜单可能不同，使用其明确标为内存加载的功能。

### 内存系统恢复原厂 kernel0

1. 先确认有匹配本机的原厂 `kernel0.bin`。从 OpenWrt 串口控制台运行 `cat /proc/mtd`，确认有 `kernel_stock` 且长度为 `00400000`。这个分区对应 `0x200000` 的原厂内核。只有其他分区名或大小不匹配时，先核对布局。
2. 在 OpenWrt 串口运行 `passwd` 设置临时 root 密码，再运行 `/etc/init.d/dropbear restart` 启动 SSH。Mac 保持网线直连，在本机备份目录执行下面的命令，把 `kernel0.bin` 传到路由器的 `/tmp`。

```bash
shasum -a 256 kernel0.bin
scp -O kernel0.bin root@192.168.1.1:/tmp/
```

在串口控制台核对长度是 `4194304` 字节，SHA‑256 与 Mac 一致。

```sh
wc -c < /tmp/kernel0.bin
sha256sum /tmp/kernel0.bin
cat /proc/mtd
```

3. 核对后写入 `kernel_stock`，再从对应 MTD 设备回读校验。`mtdN` 替换为 `/proc/mtd` 中 `kernel_stock` 的编号，只有回读校验匹配才重启。

```sh
mtd write /tmp/kernel0.bin kernel_stock
sha256sum /dev/mtdN
```

4. 如果原厂 U‑Boot 还在而启动选错了槽，在其串口菜单选进入命令行的项目（常见为 `4`）。先用 `printenv` 记录现值，将两个原厂启动标志调整为选择 `kernel0`，保存后重启，按提示用 `miwifi.bin` 恢复。

```text
setenv flag_try_sys1_failed 0
setenv flag_try_sys2_failed 1
saveenv
reset
```

5. PB‑BOOT 或 Breed 下，内核修复后回到第 6 节对应的 U 盘启动步骤。如果目标是 Padavan，恢复页可用后按第 4 步写对应 `.trx`。完成后可在 Mac 用 `sudo launchctl unload /System/Library/LaunchDaemons/tftp.plist` 停掉临时 TFTP。 [R3P 串口恢复记录](https://openwrt.org/toh/xiaomi/mi_router_3_pro) · [OpenWrt R3P 分区定义](https://github.com/openwrt/openwrt/blob/v24.10.4/target/linux/ramips/dts/mt7621_xiaomi_mi-router-3-pro.dts)

### NAND 引导损坏时，从 SPI NOR 临时启动

这一步需要焊接和能写入 3.3 V SPI NOR 的编程器。资料夹保留了 PandoraBox 的 R3P 主板图和配套镜像。下面的写入范围只适用于已确认 `Bootloader` 位于 NAND `0x0`、长度为 `0x40000` 的板子。NAND 型号、坏块和布局以实机识别及本机备份为准。

1. 用编程器把 `pb-boot-r3p-spi.bin` 从地址 `0x0` 写入 SPI NOR，例如 3.3 V 的 W25Q64，回读确认写入内容。断电后将芯片按 1 脚方向焊到 NAND 背面对应的八脚焊盘。
2. 对照本地 `板图/背面.jpg` 的红圈，各自桥接 `J10` 和 `J11` 的一对焊点，切到 SPI 启动。接上前述 UART，上电后在 SPI PB‑BOOT 菜单选命令行（常见为 `4`）。先看 NAND 是否能正常识别。发现引导区有坏块或读取错误时，先保留串口记录和本机数据。
3. Mac 继续直连 LAN，启动前面的 TFTP 服务，将资料夹里的 `pb-boot-nand-r3p-256KiB.bin` 放到 `/private/tftpboot/`。这个文件由同批 `pb-boot-nand-r3p.img` 末尾补 `0xFF` 到 **256 KiB** 得到。在 SPI PB‑BOOT 中先初始化 NAND，再从 TFTP 读入内存。确认传输大小是 `262144` 字节，也确认 `help nand` 支持 `erase_write`。

```text
nand init
setenv ipaddr 192.168.1.1
setenv serverip 192.168.1.3
tftp 0x80200000 pb-boot-nand-r3p-256KiB.bin
```

4. 只恢复 NAND 的引导区。成功后用 `nand read` 回读同一范围，用 `crc32` 比较两个内存地址的内容。确认 CRC 一致后断电，撤掉 `J10` 和 `J11` 的桥接，重新从 NAND 启动，再进 PB‑BOOT 恢复页刷普通版 Padavan，或继续第 6 节的原厂恢复。

```text
nand erase_write 0x80200000 0x0 0x40000
nand read 0x0 0x40000 0x81000000
crc32 0x80200000 0x40000
crc32 0x81000000 0x40000
```

若 NAND 本身无法识别或反复校验失败，先保存能读出的本机数据。更换 NAND 或用编程器写回时，要按具体芯片的页大小、OOB、ECC 和坏块位置处理，并保留本机 `Factory`、`Bdata` 等分区。 [PandoraBox R3P 硬件资料](https://downloads.pangubox.com:63443/%E5%88%B7%E6%9C%BA%E8%AF%B4%E6%98%8E/%E5%B0%8F%E7%B1%B3%E8%B7%AF%E7%94%B1%E5%99%A8Pro/) · [R3P SPI 救砖实作记录](https://console.flcentury.cn/archives/xiaomi_r3p_spi_flash)
