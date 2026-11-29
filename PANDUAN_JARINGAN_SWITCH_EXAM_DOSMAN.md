# Panduan Topologi 1 Switch Managed — Jaringan EXAM DOSMAN (Rak A, Rak B & Server Sekolah)

> Dokumen acuan permanen agar topologi 1 switch untuk `EXAM DOSMAN` (VLAN 250) + jaringan normal `SMAN 1 GIANYAR` (Rak A & Rak B) selalu jelas tanpa perlu menjelaskan ulang.
> *(Tidak berisi password/kredensial sensitif sehingga aman tersimpan di repository Git.)*

---

## 1. Kondisi Segmen Jaringan Sekolah Saat Ini

| Sumber / Perangkat | Segmen IP / VLAN | Keterangan |
|---|---|---|
| **Server Sekolah / Moodle** (`RB3011UiAS`) | `192.168.50.243` (LAN `192.168.50.1/24`) | Server LMS Moodle `lms.sman1-gianyar.sch.id` |
| **Uplink Ujian di RB3011 (`ether5`)** | **VLAN 250** (`BRIDGE-UJIAN-250`, gateway `10.50.0.1/22`) | DHCP pool `10.50.0.10 – 10.50.3.250` (**1.010+ siswa**), terisolasi penuh (hanya Moodle, DNS, NTP, Connectivity Check & Ruijie Cloud) |
| **ISP / Router Rak A** (`RB450Gx4`) | `10.10.9.x` (VLAN 1 bawaan Rak A) | Internet & Hotspot reguler (`SMAN 1 GIANYAR`) area Rak A |
| **ISP / Router Rak B** | `9.9.9.x` (VLAN 1 bawaan Rak B) | Internet & Hotspot reguler (`SMAN 1 GIANYAR`) area Rak B |

> **Catatan MikroTik RB3011 (`ether5`):** Port `ether5` sudah diset permanen sebagai trunk **VLAN 250 tagged** (`vlan250-grupA-eth5` pada `BRIDGE-UJIAN-250`), tanpa IP/bridge untagged, sehingga **0% bentrok** dengan DHCP/Hotspot `10.10.9.x` maupun `9.9.9.x`.

---

## 2. Mengapa Harus 1 Switch **Managed** Gigabit (Bukan Unmanaged)?

- **Dilarang memakai 1 Switch Unmanaged (switch biasa)** untuk menggabungkan kabel dari Rak A dan Rak B:
  Semua port di switch unmanaged berada di satu broadcast domain yang sama. Jika Rak A (`10.10.9.x`) dan Rak B (`9.9.9.x`) dicolok ke switch unmanaged yang sama, DHCP server Rak A dan Rak B akan langsung saling bentrok dan mengacaukan internet sekolah.
- **Dengan 1 Switch Managed Gigabit (mendukung IEEE 802.1Q VLAN):**
  - Cukup **1 switch**, **tanpa cabut-pasang kabel**, **tanpa meminta password MikroTik ke operator**.
  - Rak A, Rak B, dan `EXAM DOSMAN` dipisahkan di Level-2 (VLAN) di dalam switch yang sama sehingga **0% bentrok IP/DHCP**.

**Rekomendasi perangkat (8-port Gigabit Smart Managed):**
- **Ruijie Reyee `RG-ES208GC`** *(keunggulan: bisa ikut dipantau & di-setting dari Ruijie Cloud yang sama)*, atau
- **TP-Link `TL-SG108E`** *(Easy Smart Managed Gigabit Switch)*.

---

## 3. Skema Kabel & Pemetaan Port Switch Managed (802.1Q VLAN)

```text
  [MikroTik RB3011 Server Sekolah]
          (ether5: VLAN 250 Tagged)
                     │
                 [Port 1]
                     ▼
   ┌──────────────────────────────────────────┐
   │        1 SWITCH MANAGED GIGABIT          │
   │  VLAN 10 = Rak A   |  VLAN 20 = Rak B    │
   │  VLAN 250 = EXAM DOSMAN (Tagged)         │
   └─┬───────────┬────────────┬───────────┬───┘
     │ [Port 2]  │ [Port 3]   │ [Port 4]  │ [Port 5]
     ▼           ▼            ▼           ▼
  Router      Switch AP    Router      Switch AP
  ISP Rak A   Ruijie       ISP Rak B   Ruijie
 (10.10.9.x)  Rak A       (9.9.9.x)    Rak B
```

### Tabel Konfigurasi Port di Switch Managed

| Port Switch | Terhubung ke | VLAN 1 (Default) | PVID | Untagged VLAN | Tagged VLAN | Fungsi Jalur |
|---|---|---|---|---|---|---|
| **Port 1** | **MikroTik RB3011 (`ether5`)** — Server Sekolah | **Hapus (`Not Member`)** | `99` *(dummy)* | *(atau `VLAN 99`)* | **VLAN 250** | Uplink `EXAM DOSMAN` (`10.50.0.1/22`) |
| **Port 2** | **MikroTik ISP Rak A** (`10.10.9.x`) | **Hapus (`Not Member`)** | **10** | **VLAN 10** | — | Sumber internet/hotspot `SMAN 1 GIANYAR` Rak A |
| **Port 3** | **Switch AP Ruijie Rak A** | **Hapus (`Not Member`)** | **10** | **VLAN 10** | **VLAN 250** | Mengirim `SMAN 1 GIANYAR` (untagged) + `EXAM DOSMAN` (tagged 250) ke seluruh AP Rak A |
| **Port 4** | **MikroTik ISP Rak B** (`9.9.9.x`) | **Hapus (`Not Member`)** | **20** | **VLAN 20** | — | Sumber internet/hotspot `SMAN 1 GIANYAR` Rak B |
| **Port 5** | **Switch AP Ruijie Rak B** | **Hapus (`Not Member`)** | **20** | **VLAN 20** | **VLAN 250** | Mengirim `SMAN 1 GIANYAR` (untagged) + `EXAM DOSMAN` (tagged 250) ke seluruh AP Rak B |
| **Port 6–8** | *(Cadangan / Manajemen)* | Opsional `VLAN 99` / manajemen | — | — | — | Khusus colok laptop teknisi saat setting switch (jangan digabung ke Rak A & B bersamaan) |

### Aturan Kunci Agar 100% Tidak Bentrok
1. **Wajib hapus Port 1–5 dari VLAN 1 default** (atau sisakan Port 1–5 *Not Member* di VLAN 1), agar paket broadcast/DHCP Rak A (`VLAN 10`) dan Rak B (`VLAN 20`) tidak pernah bertemu.
2. **Jangan menghubungkan kabel lain** secara paralel antara Switch AP Rak A/B langsung ke MikroTik ISP Rak A/B — seluruh hubungan Rak A/B ke ISP-nya **melewati Switch Managed ini** (`Port 2 ↔ Port 3` dan `Port 4 ↔ Port 5`), sehingga tidak terjadi *network loop* maupun bypass VLAN.
3. **Di sisi RB3011:** cukup colok **`ether5`** ke **Port 1** Switch Managed. Port `ether4` boleh dibiarkan kosong karena Rak A & Rak B sudah dilayani dari Port 1 ini.

---

## 4. Checklist Pengaturan di Ruijie Cloud

Pastikan pengaturan berikut aktif di Ruijie Cloud agar trafik VLAN 250 mulus sampai ke HP siswa:

1. **SSID `EXAM DOSMAN`:**
   - **Security / Encryption:** `No encryption` / `OPEN` (tanpa Captive Portal)
   - **Forwarding Mode:** `Bridge`
   - **VLAN ID:** `Specified VLAN` → **`250`**
   - **Frequency Band:** `2.4G` dan `5G` aktif
   - **Client Isolation / AP Isolation:** **ON** *(mencegah siswa saling bertukar data antar-HP)*
2. **SSID `SMAN 1 GIANYAR`:**
   - **Forwarding Mode:** `Bridge`
   - **VLAN:** `Same VLAN as AP` (akan otomatis mengikuti untagged `VLAN 10` di Rak A dan `VLAN 20` di Rak B tanpa berubah IP).
3. **Pengaturan Switch Ruijie di Rak A & Rak B (`Devices → Switch`):**
   - Pastikan fitur **`DHCP Snooping` = OFF** pada switch Rak A (`RACK2`, `Rak-3`, `SwLAB_Arjuna`) & Rak B (`Sw1_Rack12`, `Swpanel1`), agar DHCP offer `10.50.x.x` dari `RB3011` (`ether5`) tidak diblokir sebagai rogue DHCP.
   - Pastikan port uplink switch AP Ruijie meneruskan **VLAN 250 (Tagged)** (default port trunk Ruijie `permit all` sudah meneruskan VLAN 250).

---

## 5. Cara Tes Cepat & Operasional Hari-H Ujian

1. **Uji SSID `SMAN 1 GIANYAR` di Area Rak A:** HP harus dapat IP **`10.10.9.x`** (bukan `9.9.9.x`, bukan `10.50.x.x`).
2. **Uji SSID `SMAN 1 GIANYAR` di Area Rak B:** HP harus dapat IP **`9.9.9.x`** (bukan `10.10.9.x`, bukan `10.50.x.x`).
3. **Uji SSID `EXAM DOSMAN` di Area Rak A & Rak B:** HP di kedua area harus dapat IP **`10.50.0.x – 10.50.3.x`** dengan gateway **`10.50.0.1`**, dan bisa membuka `https://lms.sman1-gianyar.sch.id:9443` via aplikasi **EXAM DOSMAN**, sementara akses Google/YouTube/WhatsApp terblokir.
4. **Saat Ujian Berlangsung:** cukup klik di Ruijie Cloud untuk **menonaktifkan sementara SSID `SMAN 1 GIANYAR`** dan **mengaktifkan `EXAM DOSMAN`** (lalu balikkan setelah ujian selesai — tanpa menyentuh kabel fisik sama sekali).
