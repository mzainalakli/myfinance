# MyFinance

Pencatatan keuangan pribadi yang ringan, offline, dan minimalis untuk Android. Tanpa akun, tanpa internet.
(Nama tampilan sementara; cara menggantinya: `docs/GANTI_NAMA.md`.)

## Unduh dan pasang

1. Buka **https://github.com/mzainalakli/myfinance/releases/latest** di HP.
2. Unduh **`myfinance-…-arm64-v8a.apk`** (untuk hampir semua HP Android modern). HP lama 32-bit: `armeabi-v7a`;
   emulator PC: `x86_64`.
3. Buka berkas yang diunduh. Jika diminta, izinkan **"Pasang aplikasi dari sumber tidak dikenal"** untuk browser/penyimpan
   berkas yang dipakai (Pengaturan → Aplikasi → *Akses khusus* → *Pasang aplikasi tak dikenal*; lokasi menu beda tiap merek).
4. Pembaruan: unduh rilis terbaru dan pasang di atas yang lama (data tetap, selama berasal dari rilis resmi).

Catatan: bila sebelumnya memasang APK debug/uji, aplikasi itu harus di-uninstall sekali (lihat `docs/RILIS.md`).

## Cara pakai

- **Catat**: tombol **Catat** (kanan bawah), atau widget layar utama (**+ Keluar / + Masuk**),
  atau tekan lama ikon aplikasi. Pilih kategori, ketik nominal di numpad, **Simpan**.
- **Scan faktur Taiwan (電子發票)**: di sheet Catat (jenis Keluar) ketuk ikon **pemindai QR** di samping chip mata uang →
  arahkan kamera ke **QR kiri** struk (QR kanan hanya lanjutan daftar barang) → nominal (TWD), tanggal, dan kategori/catatan
  terisi → pilih kategori bila toko belum dikenal → **Simpan**. Toko dikenali dari NPWP penjual (8 digit) yang diingat
  secara lokal; scan faktur yang sama dua kali ditolak (ada pilihan *Lihat catatan*). Batasan: nama toko tidak ada di QR,
  nama barang berencoding Big5 tidak didekode (catatan dikosongkan), jam transaksi tidak ada di QR (tanggal hari ini memakai
  jam sekarang, tanggal lain pukul 12:00). Butuh izin **kamera** (diminta saat pertama dipakai); aplikasi tetap tanpa internet.
- **Riwayat**: dikelompokkan per hari. Geser ke kanan untuk ubah, ke kiri untuk hapus (bisa diurungkan).
  Chip periode dan tombol filter menempel di bawah judul (di luar jalur tombol Catat). Ikon bagikan di atas mengekspor CSV sesuai filter.
- **Statistik**: donat per kategori, batang per bulan, tren selisih. Mengikuti filter yang sama; per satu mata uang.
- **Beranda**: tampil per bulan. Ganti bulan dengan panah di kartu saldo (ketuk nama bulan untuk kembali ke bulan ini).
  Di bawahnya ada grafik **pemasukan vs pengeluaran** 6 bulan terakhir, dan ringkasan piutang/hutang.
- **Piutang & hutang**: buka dari kartu *Piutang & hutang* di Beranda. Catat per orang: **piutang** (orang itu berutang
  kepada kamu) atau **hutang** (kamu berutang). Catat pengembalian sebagian atau penuh; sisa dihitung otomatis.
  Beri **waktu pengingat** agar notifikasi muncul pada saat itu (Android bisa menundanya beberapa menit untuk hemat baterai).
  Notifikasi tidak menampilkan nominal. Piutang/hutang tidak dihitung dalam saldo dan tidak ikut ekspor CSV.
- **Pengaturan** (ikon di Beranda): mata uang/jenis default, tema, format angka, kelola kategori (ubah nama/ikon/warna, hapus, arsip + pulihkan, pindahkan transaksi, urut dengan drag), ekspor semua.
- **Ekspor lalu impor CSV**: Riwayat (ikon bagikan, sesuai filter) atau Pengaturan → *Ekspor semua data* menghasilkan
  berkas CSV. Pengaturan → *Impor data (CSV)* membaca berkas itu kembali: pilih berkas → pratinjau (jumlah valid, duplikat,
  baris bermasalah, kategori baru, total per mata uang) → pilih mode → Impor. Tersedia juga template CSV kosong.
  - **Gabungkan** (default): menambah yang belum ada dan melewati duplikat, jadi mengimpor berkas yang sama dua kali aman.
  - **Ganti semua**: menghapus semua transaksi sekarang lalu mengisi dari berkas. Cadangan CSV data sekarang dibuat otomatis
    lebih dulu (bisa dibagikan). Pakai ini untuk memulihkan di HP baru.
  Format: `docs/FORMAT_CSV.md`.
- Rekap selalu terpisah per mata uang; tidak ada konversi kurs.

## Membangun

Butuh Flutter stable, JDK 17+, Android SDK.

```
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # hanya bila mengubah tabel drift
flutter analyze && flutter test
flutter build apk --debug
```

Rilis bertanda tangan dibuat otomatis oleh GitHub Actions: lihat `docs/RILIS.md`.

## Struktur

```
lib/core/        tema + token, Money, database (drift), util, string
lib/features/    transactions, stats, settings, widget
android/         Kotlin: popup (QuickAddActivity), widget, shortcut
docs/            RILIS.md, GANTI_NAMA.md
```

Keputusan desain: `DECISIONS.md`.
