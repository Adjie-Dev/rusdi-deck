---
version: alpha
name: Rusdi Deck
description: Tata letak dan ukuran mengikuti Macro Deck 3.1.2, diukur dari aplikasi yang terpasang di PC dan HP. Warna bebas diganti pengguna.
colors:
  primary: "#2196F3"
  background: "#121212"
  panel: "#1A1A1A"
  card: "#242424"
  elevated: "#2A2A2A"
  border: "#333333"
  border-light: "#404040"
  text: "#FFFFFF"
  muted: "#A0A0A0"
  faint: "#666666"
  danger: "#EF4444"
  success: "#22C55E"
  warning: "#F59E0B"
typography:
  title:
    fontFamily: Segoe UI
    fontSize: 21px
    fontWeight: 700
    lineHeight: 1.25
  heading:
    fontFamily: Segoe UI
    fontSize: 17px
    fontWeight: 600
    lineHeight: 1.25
  subtitle:
    fontFamily: Segoe UI
    fontSize: 14px
    fontWeight: 400
    lineHeight: 1.5
  body:
    fontFamily: Segoe UI
    fontSize: 13px
    fontWeight: 400
    lineHeight: 1.5
  control:
    fontFamily: Segoe UI
    fontSize: 13px
    fontWeight: 600
    lineHeight: 1.25
  caption:
    fontFamily: Segoe UI
    fontSize: 12px
    fontWeight: 600
    lineHeight: 1.25
    letterSpacing: 0.05em
  mono:
    fontFamily: Consolas
    fontSize: 13px
    fontWeight: 600
    lineHeight: 1.25
rounded:
  sm: 5px
  md: 6px
  lg: 10px
  xl: 13px
spacing:
  xs: 3px
  sm: 6px
  md: 10px
  lg: 13px
  xl: 20px
  xxl: 26px
components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.text}"
    typography: "{typography.control}"
    rounded: "{rounded.md}"
    height: 38px
    padding: 18px
  button-secondary:
    backgroundColor: "{colors.card}"
    textColor: "{colors.muted}"
    typography: "{typography.control}"
    rounded: "{rounded.md}"
    height: 38px
    padding: 18px
  field:
    backgroundColor: "{colors.background}"
    textColor: "{colors.text}"
    typography: "{typography.body}"
    rounded: "{rounded.md}"
    height: 38px
    padding: 10px
  card:
    backgroundColor: "{colors.panel}"
    textColor: "{colors.text}"
    rounded: "{rounded.lg}"
    padding: 13px
---

# Rusdi Deck

## Overview

Aplikasi untuk satu orang: HP jadi papan tombol, PC jadi tempat mengaturnya. Acuan tampilannya Macro Deck 3.1.2: jendela PC 1280x800, layar HP lewat scrcpy, dan kode sumber resminya (Apache-2.0). Nama, logo, dan gambar mereknya tidak dipakai.

## Colors

Warna di atas adalah tema gelap. `primary` bernama `accent` di kode. Tema terang: latar #FFFFFF, panel #F5F5F5, kartu #EBEBEB, garis #E0E0E0, garis terang #D0D0D0, tulisan #121212, redup #666666, paling redup #999999, bahaya #DC2626, berhasil #16A34A, peringatan #D97706. Semua bisa diganti di Pengaturan, jadi kode selalu mengambil warna dari tema, tidak pernah menulis angka sendiri.

Bagian terpilih di menu memakai warna utama 15% dengan tulisan warna utama. Bagian terpilih di deretan pilihan (segmen, tab) memakai warna utama penuh dengan tulisan putih.

## Typography

Memakai huruf bawaan sistem: Segoe UI di Windows, Roboto di Android. Tidak ada huruf yang dibawa aplikasi. Hanya lima ukuran: 12, 13, 14, 17, 21.

## Layout

- Bilah atas 52: tombol menu di kiri, pilihan profil 288x38 di tengah, ikon WiFi di kanan.
- Menu kiri 220, atau 69 saat dilipat. Baris 44, jarak antarbaris 3, tepi 6. Ikon berpusat di 32, tulisan mulai di 57. Kelompok dipisah garis.
- Panel folder kanan 208, atau 44 saat dilipat. Kepala 46, baris 36, kaki berisi tombol Folder baru.
- Bilah bawah 24.
- Editor tombol: baris judul 42, kartu tampilan 300 di kiri, pemicu dan aksi di kanan.

## Shapes

Kotak widget: acuan 120, jarak 12, sudut 22, tepi dalam 12, lalu semuanya diskalakan bersama. Sudutnya lingkaran biasa. Kotak kosong di PC punya garis 1px, di HP tidak bergaris dan hanya sedikit lebih terang dari latar.

## Components

Ikon memakai Lucide, garis 2 pada kotak 24. Tombol dan isian setinggi 38, yang kecil 26. Sakelar 32x18, bulatannya `muted` saat mati. Kartu aksi punya garis kiri 3 sesuai jenisnya.

Widget yang isinya banyak (mixer, musik, chat, tugas, hitung mundur) punya bentuk sendiri untuk satu kotak: satu ikon atau cincin dan satu angka, lalu bertambah lengkap di ukuran lebih besar. Tombol di dalamnya setinggi minimal 32. Merah dan kuning hanya dipakai di widget tanpa warna sendiri, supaya tidak bertabrakan dengan warna pilihan.

Layar redup di HP: hitam penuh, jam 92, tanggal 17, lagu 16, abu-abu terang. Letaknya bergeser tiap menit.

Widget layar utama Android: latar `panel` 95%, sudut 20, tombol setinggi 60 dengan sudut 12 dan warna tombolnya sendiri. Kepala 40 berisi judul (memilih isi) dan tombol berhenti; hilang kalau tingginya cuma satu baris.

## Do's and Don'ts

- Ukuran baru harus diukur dari acuan, bukan dikira-kira.
- Tidak ada efek riak saat ditekan di PC. Umpan balik cukup perubahan warna.
- Halaman yang isinya belum berfungsi tidak ditampilkan di menu.
