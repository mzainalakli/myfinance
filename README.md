# MyFinance

> **Ini branch versi AI (`claude/versi-ai`): aplikasi "MyFinance AI".** Berbeda dari versi biasa di `main`,
> versi ini memakai **internet** dan **mikrofon** untuk fitur *Catat dengan bicara* (Claude atau Gemini).
> Kalimat "offline" di bawah berlaku untuk versi biasa.

## Catat dengan bicara (versi AI)

1. Pengaturan → **Asisten AI** → pilih Claude atau Gemini, isi API key, tekan **Simpan & tes koneksi**.
   Key Claude: platform.claude.com. Key Gemini: aistudio.google.com. Pemakaian API bisa dikenai biaya.
2. Di Beranda tekan ikon mikrofon, lalu bicara (langsung diproses saat selesai) atau ketik lalu **Proses**, mis. *"pinjamkan Budi 100 ribu, ingatkan tanggal 5"*.
3. Periksa kartu hasilnya, ubah bila perlu, lalu **Simpan**. Tidak ada yang tersimpan tanpa konfirmasi.

Yang dikirim ke penyedia: teks ucapan, nama kategori, nama orang, tanggal hari ini, dan mata uang bawaan.
Saldo dan riwayat tidak dikirim. Pengenalan suara memakai layanan bawaan Android, yang bisa memakai internet.

**Pemasangan:** terpisah dari versi biasa (`app.myfinance.ai`), jadi data **tidak otomatis ikut**.

**Rilis:** setiap push ke branch ini membuat rilis `ai-v…`; tidak ditandai *latest*.
**Membawa perbaikan dari versi biasa:** `git merge origin/main` di branch ini. Jangan gabungkan branch ini ke `main`.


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
  Nominal bisa dihitung langsung dengan **+ − × ÷** (× ÷ lebih dulu), mis. `25.000 × 3 + 5.000`; hasilnya tampil di bawah dan itu yang disimpan.
- **Scan faktur Taiwan (電子發票)**: di sheet Catat (jenis Keluar) ketuk ikon **pemindai QR** di samping chip mata uang →
  arahkan kamera ke **QR kiri** struk (QR kanan hanya lanjutan daftar barang) → nominal (TWD), tanggal, dan kategori/catatan
  terisi → pilih kategori bila toko belum dikenal → **Simpan**. Toko dikenali dari NPWP penjual (8 digit) yang diingat
  secara lokal; scan faktur yang sama dua kali ditolak (ada pilihan *Lihat catatan*). Batasan: nama toko tidak ada di QR,
  nama barang berencoding Big5 tidak didekode (catatan dikosongkan), jam transaksi tidak ada di QR (tanggal hari ini memakai
  jam sekarang, tanggal lain pukul 12:00). Butuh izin **kamera** (diminta saat pertama dipakai); aplikasi tetap tanpa internet.
- **Riwayat**: dikelompokkan per hari. Geser ke kanan untuk ubah, ke kiri untuk hapus (bisa diurungkan).
  Chip periode dan tombol filter menempel di bawah judul (di luar jalur tombol Catat). Ikon bagikan di atas mengekspor CSV sesuai filter.
- **Statistik**: donat per kategori, batang per bulan, tren selisih. Mengikuti filter yang sama; per satu mata uang.
- **Beranda**: menampilkan keuangan **keseluruhan** (sepanjang waktu), bukan per bulan. Kartu *Keuangan saya* berisi
  saldo kas, piutang, hutang, dan posisi bersih (saldo + piutang − hutang) per mata uang. Di bawahnya ada grafik
  **pemasukan vs pengeluaran** 12 bulan terakhir yang punya data.
- **Lunasi sekaligus**: di *Piutang & hutang* (semua orang) atau di halaman satu orang, tekan **Lunasi semua hutang** /
  **Terima semua piutang**. Ada konfirmasi berisi total; kas ikut tercatat.
- **Catat utang & piutang**: di tombol *Catat*, pilih **Beri pinjaman** / **Bayar utang** (Keluar) atau **Pinjam (utang)** /
  **Terima pengembalian** (Masuk), lalu pilih orang (atau tambah orang baru). Kas ikut otomatis: pinjam menambah kas dan
  membuat hutang; beri pinjaman mengurangi kas dan membuat piutang; pengembalian mengubah kas sesuai arahnya.
- **Piutang & hutang**: buka dari kartu *Keuangan saya* di Beranda. Daftar per orang; catat pengembalian sebagian atau
  penuh; sisa dihitung otomatis.
  Beri **waktu pengingat** agar notifikasi muncul pada saat itu (Android bisa menundanya beberapa menit untuk hemat baterai).
  Pengingat **per orang**: satu notifikasi untuk tiap orang yang punya piutang atau hutang belum lunas, dengan waktu paling awal.
  Notifikasi tidak menampilkan nominal. Transaksi kas dari utang/piutang dikelola dari menu ini (tidak bisa diubah atau
  dihapus dari Riwayat).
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
