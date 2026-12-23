# Peta fitur Macro Deck untuk Rusdi Deck

Disusun 23 Desember 2026, status diperbarui di hari yang sama setelah tahap 10. Sumber: kode Macro Deck 3.1.2 (commit f2b90f7), dokumentasi resminya, dan registry Store per 22 Desember 2026.

Arti status:

- **Ada**: sudah jalan di Rusdi Deck.
- **Sebagian**: ada, tapi belum selengkap Macro Deck.
- **Belum**: belum dibuat.

Kolom "Di PC ini" diisi dari Start Menu, aplikasi Store Windows, dan daftar perangkat. "Tidak ditemukan" berarti tidak muncul di sana, bukan jaminan mutlak tidak ada.

## 1. Inti deck

| Fitur Macro Deck | Status | Catatan |
|---|---|---|
| Profil, folder bertingkat, grid bebas, ukuran widget bebas | Ada | |
| Banyak tampilan per tombol (state), banyak label, ikon, warna | Ada | |
| Pemicu ketuk, tahan, ketuk dua kali, sentuh | Ada | "Lepas" belum |
| Beberapa aksi berurutan, jeda, kalau/maka | Ada | |
| Blok Switch, Repeat, While | Ada | |
| Variabel buatan sendiri dan template `{{ }}` | Sebagian | Filter teks/angka belum |
| Variabel warna, warna turunan, warna dari cover album | Sebagian | Warna bernama seperti `$utama` sudah, warna dari cover belum |
| Edit JSON, urungkan, gandakan widget | Ada | |
| Pilih banyak widget, salin, potong, tempel, tempel gaya saja | Ada | |
| Gambar sendiri di tombol, seret gambar atau aplikasi ke tombol | Ada | SVG belum |
| Paket ikon | Sebagian | 2.211 ikon Lucide, belum bisa menambah paket |
| Font sendiri | Ada | |
| Script (aksi yang dipakai ulang) | Ada | |
| Automation (jalan sendiri tanpa ditekan) | Sebagian | Jam, tiap sekian menit, nilai berubah, HP tersambung, aplikasi, lagu, dan acara kalender. Cron dan email belum |
| Profil pindah sendiri mengikuti aplikasi yang aktif | Ada | |
| Ekspor, impor, cadangan terjadwal | Ada | |
| Beberapa HP | Ada | Profil awal per HP belum |
| Lewat kabel USB | Belum | |
| Pusat notifikasi, pertanyaan di HP (Ask a question) | Belum | |
| Bahasa Indonesia | Ada | |

## 2. Aplikasi HP

| Fitur | Status |
|---|---|
| Menemukan PC sendiri, pairing kode, tema, putar layar, getar, layar tetap nyala | Ada |
| Geser untuk pindah folder | Ada |
| Geser dua jari untuk pindah profil | Ada |
| Redup saat diam, sentuhan pertama hanya membangunkan | Ada |
| Screensaver jam dan lagu yang diputar | Ada |
| Aksi ke HP: kecerahan, layar nyala/mati, getar, putar layar, bawa ke depan, screenshot | Sebagian (kecerahan, redup, bangun, getar, putar layar) |
| Buka sendiri setelah HP menyala | Belum |
| Tag NFC, jalankan dari Tasker/MacroDroid | Belum |
| Beberapa PC sekaligus | Belum |
| Tombol suara di layar utama HP | Ada (tidak ada di Macro Deck) |

## 3. Widget

| Widget | Status |
|---|---|
| Tombol, slider, meter (gauge), grafik, jam | Ada |
| Batas warna bertingkat di meter, grafik, slider | Ada |
| Pemutar musik dengan cover | Ada |
| Kalender (agenda, acara berikutnya) | Ada, perlu login Google |
| Cuaca | Ada |
| Hitung mundur, stopwatch | Ada |
| Baterai | Ada (baterai HP) |
| Kotak masuk email | Belum |
| Berita (RSS) | Belum |
| Chat dan statistik Twitch, chat dan statistik YouTube | Ada, perlu dihubungkan |
| Sesi Jellyfin, AdGuard Home | Belum |

## 4. Integrasi bawaan (36)

| Integrasi | Di PC ini | Status |
|---|---|---|
| System (volume, buka aplikasi, perintah, daya, notifikasi, tutup aplikasi, pilih perangkat audio) | Ya | Ada |
| Keyboard | Ya | Sebagian (tahan/lepas tombol dan urutan belum) |
| Variables | Ya | Ada |
| Mouse, Clipboard | Ya | Ada |
| Scripts | Ya | Ada |
| Companion (aksi ke HP), ADB | Ya | Sebagian (tanpa ADB) |
| Google Calendar | Akun Google | Ada, baca saja |
| Weather | Tanpa akun | Ada |
| Discord (mute asli, deafen, pindah channel, volume, Rich Presence) | Ya | Ada, tanpa Rich Presence |
| Discord Webhooks | Ya | Ada |
| OBS Studio (36 aksi tercatat) | Ya | Ada, belum dicoba dengan OBS sungguhan |
| Streamlabs Desktop | Ya | Ada, belum dicoba dengan Streamlabs sungguhan |
| Spotify | Ya | Ada lewat kontrol media Windows, tanpa login |
| Steam | Ya | Ada (buka game) |
| Twitch, YouTube | Perlu akun | Ada, perlu dihubungkan |
| HTTP/JSON | Umum | Ada, ditambah WebSocket |
| Email (IMAP), Outlook Calendar, RSS | Outlook classic ada | Belum |
| Ping, Wake on LAN | Umum | Belum |
| Delegate (kendalikan PC lain) | Perlu PC kedua | Belum |
| WebNowPlaying, YouTube Music Desktop | Tidak ditemukan | Belum |
| Voicemeeter, SoundPad, SinusBot, Streamer.bot, Meld Studio, AutoHotkey | Tidak ditemukan | Belum |
| Home Assistant, Jellyfin, AdGuard Home | Tidak ditemukan | Belum |

## 5. Store: 64 plugin dan 6 paket ikon

Tiga yang pernah dipasang di Macro Deck PC ini ditandai **(terpasang)**.

### Cocok dengan PC ini

| Kebutuhan | Plugin Store |
|---|---|
| Limit AI | Claude Usage **(terpasang)**, Usage Meter for Claude, Windsurf Gauges |
| Volume per aplikasi | SysVolumeMixer **(terpasang)**, VolumeMixerPlugin |
| Musik dari aplikasi apa pun | System Media **(terpasang)** |
| Ganti speaker/headset/mic | Audio Device Switcher |
| Soundboard | SoundBox, SoundDropper, Discord Soundboard |
| Lirik berjalan | Synced Lyrics for Spotify |
| Spotify lebih dalam | SpicetifyDeck |
| Sensor PC | HWiNFODeck, GPU-Z, Libre Hardware Monitor |
| Dua monitor (kecerahan, resolusi, jendela) | ScreenxDeck, Multi-Display VCP Client |
| Mode kerja (buka/tutup sekumpulan program) | Workspace Modes |
| VS Code | VS Code Plugin |
| Daftar tugas | Todo List |
| Baterai perangkat | Device Battery Info, Battery Widget |
| Kalender bulanan | calendar |
| Hotkey sistem, overlay desktop | System Hotkeys, Desktop Overlay |
| Gambar dan tombol | Image Slideshow, Custom Button |
| Hiburan | Macrogotchi, Metronome |
| Meeting | MuteDeck (Zoom ada, MuteDeck tidak ditemukan) |
| MIDI | MIDI Router |

### Butuh aplikasi atau alat yang tidak ditemukan di PC ini

- Audio: SteelSeries GG Sonar, WaveLink Bridge, Mixalune, MusicBee, foobar2000 (BeefWeb), Feishin, NetEase, YTM Synced Lyrics.
- Studio: REAPER, Dorico, Eclectic.
- Perangkat: Philips Hue, Tuya, Razer, OpenRGB, G Hub, Elgato Stream Deck, kamera IP, printer 3D (OctoPrint, Printer Control).
- Permainan: FiveM/RedM, ETS2/ATS, Minecraft, Medal.
- Lainnya: TeamSpeak 3, Vesktop, PowerToys, Vikunja, Super Productivity, CountTogether, ComfyUI, Weatherzone (Australia).
- NVIDIA VRAM Monitor tidak akan jalan: GPU di sini AMD Radeon RX 6600 XT.

### Paket ikon

Powered Steel, Black & Gold Luxury, mdi-icons, Colorful Generic, Simple Hand-drawn hitam dan putih.

## 6. Tiga cara mendapatkan "semuanya"

**A. Tulis ulang semuanya di Rusdi Deck.** Paling ringan saat jalan. Kelemahannya: integrasi untuk aplikasi atau alat yang tidak dimiliki tidak bisa diuji sungguhan.

**B. Fitur inti lengkap, integrasi yang dipakai ditulis langsung, sisanya lewat sambungan umum.** Sambungan umum berupa HTTP, WebSocket, perintah, dan pembaca JSON yang diatur dari jendela Rusdi Deck tanpa menulis kode.

**C. Jalankan plugin Store asli.** Protokol plugin Macro Deck terbuka (JSON lewat HTTP dan WebSocket), jadi secara teknis mungkin. Kelemahannya RAM: saat tiga plugin terpasang di PC ini, tiga proses `dotnet.exe` dan tiga `conhost.exe` memakai 132,1 MB. Ditambah Rusdi Deck yang terukur 138,4 MB saat jendelanya dipakai, totalnya sekitar 270 MB dan melewati batas 200 MB.
