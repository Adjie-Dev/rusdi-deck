# Rencana Rusdi Deck

Disusun 23 Desember 2026. Menggantikan urutan kerja di rencana awal. Daftar fitur lengkap ada di `peta-macro-deck.md`.

## Tujuan

Pengganti Macro Deck untuk dipakai sendiri: semua yang relevan buat pemiliknya, bisa diatur dari jendela tanpa menulis kode, dan data tetap di PC sendiri. Pemakaian utama: soundboard spontan saat ngobrol langsung dengan pacar. Pemakaian lain: ngoding dan kerja, main game dan Discord, live streaming dan rekam, santai dan musik.

## Keputusan yang sudah diambil

| Hal | Keputusan |
|---|---|
| Cakupan | Yang relevan saja, bukan semua 36 integrasi dan 64 plugin |
| Soundboard | Suara dicari dari nama file atau nama folder, di mana pun letaknya. Tidak perlu dipindah ke folder tertentu |
| Discord | Status mute asli |
| Google Calendar | Baca saja |
| Volume | Mixer penuh: master, perangkat, mic, dan tiap aplikasi |
| Musik | Kontrol lagu yang sedang diputar, tanpa login Spotify |
| Streaming | Rekam, Twitch, YouTube, TikTok, Kick, Rumble, dan sambungan buatan sendiri |
| Posisi HP | Diambil saat perlu dan menyala di meja. Buka cepat dikerjakan lebih dulu |
| Batas | RAM semua proses di PC di bawah 200 MB, ukuran di HP di bawah 90 MB |

## Cara yang dipertimbangkan

1. **Inti lengkap ditambah integrasi yang dipakai (dipilih).** Ditulis langsung di Rust, jadi ringan. Yang tidak dibuatkan bisa disambungkan lewat HTTP, WebSocket, atau perintah.
2. **Tulis ulang semuanya.** Ditolak: integrasi untuk alat yang tidak dimiliki tidak bisa diuji.
3. **Jalankan plugin Store asli.** Ditolak: tiga plugin saja memakai 132,1 MB, total jadi sekitar 270 MB.

## Yang sudah dibuktikan sebelum rencana ini ditulis

| Hal | Bukti |
|---|---|
| Cari suara di drive C | Indeks pencarian Windows: 274 file dalam 183 ms, kata "nyocot" ketemu dalam 342 ms |
| Drive D dan E | Tidak masuk indeks Windows. E selesai disisir 1,7 detik, D belum selesai dalam 50 detik |
| Limit Claude Code | `claude -p /usage` selesai 11,8 detik, angkanya tersimpan di `~/.claude.json` bagian `cachedUsageUtilization`. File statusline tidak perlu diubah |
| Limit Codex | Gagal: login Codex sudah dicabut (401 `token_revoked`). Perlu `codex login` lagi |
| Twitch | Login tanpa client secret tersedia untuk aplikasi Public, chat lewat EventSub WebSocket |
| YouTube | Chat live 5 unit per panggilan dari jatah 10.000 per hari, jumlah penonton tersedia |
| Rumble | URL resmi berisi penonton, pengikut, chat terbaru, dan rant. Hanya bisa dibaca |
| Kick | Kirim chat dan data channel resmi. Membaca chat secara resmi butuh alamat internet publik |
| TikTok | Tidak ditemukan API resmi untuk chat dan penonton live |
| Discord | Status asli bisa dibaca oleh aplikasi yang belum disetujui selama akunnya masuk daftar penguji (maksimal 50 orang) |

## Urutan kerja

Tiap tahap selesai dengan versi yang sudah terpasang di PC dan HP, lolos tes, dan diukur RAM-nya.

Per 23 Desember 2026 kode tahap 1 sampai 10 sudah ditulis dan lolos tes. Yang belum dicoba dengan layanan sungguhan ada di bagian "Belum dibuktikan".

### 0. Bereskan sisa

- Pasang perbaikan tinggi kotak isian di PC.
- Hapus entri HP dobel `14fc724a78b98229` (devices.json dicadangkan dulu), sisakan `484292ec5cf7627c`.
- Uji sambung ulang otomatis: host dimulai ulang, WiFi HP mati lalu nyala.

### 1. Limit AI

- Widget limit dengan dua tampilan: cincin (5 jam dan mingguan) dan batang. Isi: persen terpakai, waktu reset, dan kapan angkanya diambil.
- Warna berubah di batas yang bisa diatur sendiri.
- Variabel `claude_5jam`, `claude_mingguan`, `claude_reset`, dan pasangannya untuk Codex, bisa dipakai di tombol mana pun.
- Claude: hanya bagian `cachedUsageUtilization` yang dibaca. Disegarkan lewat `claude -p /usage` saat widget terlihat dan angkanya lebih tua dari 10 menit, atau saat widget diketuk. Kalau gagal, jeda diperpanjang sampai 30 menit.
- Codex: lewat `codex app-server`. Kalau login habis, widget menulis "Login Codex dulu", bukan angka lama.
- File token login tidak pernah dibuka.

### 2. Soundboard spontan

- Kotak cari di jendela PC dan di HP. Ketik sebagian nama file atau nama folder, misalnya "nyocot" atau "download", hasil langsung muncul dan bisa dicoba.
- Dari hasil cari, satu ketukan untuk menjadikannya tombol.
- File tetap di tempat asalnya. Kalau file pindah, Rusdi Deck mencarinya lagi lewat nama dan ukuran file, dan memberi tahu kalau tidak ketemu.
- Semua drive memakai daftar buatan sendiri yang disusun pelan di latar belakang dan disimpan, jadi pencarian berikutnya langsung. Indeks Windows tidak dipakai karena hanya mencakup drive C.
- File suara bawaan program dan game disembunyikan, dengan pilihan untuk menampilkannya.
- HP hanya menerima nama dan nomor hasil pencarian, dan hanya bisa memutar file yang ada di hasil itu.
- Buka cepat: waktu dari membuka aplikasi sampai tombol bisa ditekan diukur, lalu dipangkas.

### 3. Google Calendar

- Widget agenda, acara berikutnya dengan hitung mundur, dan tampilan bulanan.
- Ketuk acara untuk melihat detail. Tombol gabung meeting membuka tautan di PC.
- Izin `calendar.readonly` saja. Token disimpan terenkripsi oleh Windows (DPAPI).

### 4. Otomatis

- Automation: aksi berjalan sendiri saat jam tertentu, tiap sekian menit, variabel berubah, HP tersambung, aplikasi dibuka atau aktif, lagu berganti, dan acara kalender akan mulai.
- Script: rangkaian aksi yang dipakai ulang banyak tombol.
- Blok ulangi, selama, dan pilihan bercabang.
- Profil pindah sendiri mengikuti aplikasi atau game yang aktif.
- Batas rantai otomatis supaya dua automation tidak saling memicu tanpa henti.

### 5. Editor lebih nyaman

- Gambar sendiri di tombol, bisa diseret dari Explorer.
- Pilih banyak widget, salin, potong, tempel, dan tempel gaya saja.
- Warna bertingkat di meter, grafik, dan slider. Variabel warna untuk mengganti warna seluruh deck sekaligus.
- Font dan paket ikon tambahan.
- Ekspor dan impor profil, cadangan terjadwal.

### 6. Santai dan musik

- Pemutar musik dengan judul dan cover dari aplikasi apa pun yang tampil di kontrol media Windows.
- Volume mixer penuh, seperti Volume Mixer di Windows: master, tiap perangkat keluaran, tiap mic, dan tiap aplikasi yang sedang bersuara, masing-masing dengan slider, bisu, dan level suara yang bergerak.
- Mixer tersedia sebagai satu widget (aplikasi baru muncul sendiri) dan sebagai slider atau tombol terpisah untuk aplikasi tertentu.
- Pindah speaker ke headset dan pilih mic dari mixer yang sama.
- Cuaca Open-Meteo.
- Lirik berjalan. Judul lagu dikirim ke layanan lirik di internet, jadi bawaannya mati. Sakelarnya ada di isian widget lirik.

### 7. Discord dan game

- Mute dan deafen dengan status asli, pindah dan keluar voice channel, volume orang lain.
- Soundboard ke mic lewat VB-CABLE.
- Buka game Steam dari daftar yang terpasang.
- Suhu CPU dan GPU. Sumber datanya dipilih setelah diuji di PC ini.

### 8. Rekam dan streaming

- OBS: scene, rekam, jeda, replay, sumber, filter, volume, dan status asli di tombol. Lalu Streamlabs Desktop.
- Satu widget chat gabungan dan satu widget jumlah penonton gabungan untuk platform yang sedang dipakai.

| Platform | Yang dibuat | Batasnya |
|---|---|---|
| Twitch | Chat, penonton, klip, judul, kategori | |
| YouTube | Chat, penonton, suka, judul | Jatah harian Google |
| Rumble | Penonton, pengikut, chat terbaru, rant | Tidak bisa mengirim chat |
| Kick | Penonton, judul, kirim chat | Baca chat menyusul, karena cara resminya butuh alamat publik |
| TikTok | Tombol TikTok LIVE Studio lewat hotkey | Chat dan penonton tidak dibuat selama tidak ada jalur resmi |
| Lainnya | Sambungan HTTP dan WebSocket buatan sendiri | Tergantung layanannya |

### 9. Kerja dan alat umum

- Mode kerja: satu tombol membuka sekumpulan program dan menutup yang lain.
- HTTP/JSON, WebSocket, webhook, clipboard, mouse, atur jendela, kecerahan monitor.
- Hitung mundur, stopwatch, daftar tugas, VS Code.

### 10. HP di meja

- Redup otomatis, sentuhan pertama hanya membangunkan.
- Screensaver jam dan lagu dengan posisi yang bergeser pelan.
- Geser dua jari untuk pindah profil, baterai HP, aksi ke HP (kecerahan, getar, layar), widget suara di layar utama Android.
- Widget layar utama menekan tombol lewat alamat `/tap` di PC, dengan token HP dan sertifikat yang sama dengan aplikasinya. Aplikasi tidak perlu terbuka. Isinya semua suara atau satu folder, dipilih dengan mengetuk judul widget.

## Belum dibuktikan

| Hal | Kenapa |
|---|---|
| OBS dan Streamlabs sungguhan | WebSocket OBS masih mati |
| Discord asli, suara ke mic Discord | Perlu aplikasi di Developer Portal dan VB-CABLE |
| Google Calendar, Twitch, YouTube, Kick, Rumble | Perlu login atau alamat dari pemiliknya |
| Limit Codex | Login Codex sudah dicabut |
| Mode kerja, mengubah kecerahan monitor, HTTP ke alat sungguhan | Belum dicoba di PC ini supaya tidak mengganggu |

## Tidak dibuat

Voicemeeter, SoundPad, SinusBot, Streamer.bot, Meld Studio, AutoHotkey, Home Assistant, Jellyfin, AdGuard Home, dan plugin Store untuk alat yang tidak ditemukan di PC ini. Email, RSS, Outlook Calendar, dan Delegate juga tidak masuk karena belum diminta. Semuanya bisa ditambahkan kalau nanti dibutuhkan.

## Yang harus dilakukan pemilik

| Sebelum tahap | Langkah |
|---|---|
| 0 | Tutup jendela Rusdi Deck |
| 1 | Jalankan `codex login` kalau mau limit Codex tampil |
| 3 | Buat OAuth client Desktop di Google Cloud, set ke "In production" |
| 7 | Buat aplikasi di Discord Developer Portal, pasang ulang VB-CABLE, restart PC |
| 8 | Nyalakan WebSocket di OBS, login platform yang dipakai |

## Cara menguji

- `cargo test`, `cargo clippy`, `flutter test`, dan `flutter analyze` dijalankan bersamaan di tiap tahap.
- Uji di HP asli. Untuk yang akan mengganggu HP atau data asli, pakai emulator ringan (`Emulator Hemat` di Start Menu, Android 11) dengan PC percobaan: `RUSDI_PERCOBAAN=<folder> cargo test pc_percobaan -- --ignored --nocapture`. PC percobaan memakai port 47810 dan data sementara.
- RAM semua proses dihitung dengan `tools\ukur-ram.ps1`, termasuk program bantu yang dijalankan sebentar seperti `claude` dan `codex`.
- Angka limit dibandingkan dengan `/usage`, agenda dengan Google Calendar, status mute dengan Discord, scene dengan OBS.
- Koneksi keluar dipantau: hanya ke layanan yang dinyalakan sendiri.
