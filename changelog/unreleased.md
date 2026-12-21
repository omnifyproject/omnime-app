# Unreleased — Omnime App

- Hapus Data Lokal tidak lagi menghapus riwayat atau daftar tersimpan di akun.
- Completion menunggu konfirmasi penyimpanan; antrean lokal tetap ada saat jaringan gagal. Checkpoint Supabase memakai revisi server agar progres baru tidak ikut tertimpa.
- Batas daftar Lanjutkan Menonton tidak lagi menghapus progres dari penyimpanan.
- Migrasi Supabase memindahkan semua halaman berdasarkan cursor per akun. Data tontonan baru beralih setelah impor selesai, sehingga pemasangan ulang tidak mengimpor kembali bookmark yang dihapus.
- Antrean completion lama tidak memulihkan riwayat yang sudah dihapus. Daftar yang terbuka ikut berpindah setelah cutover terkonfirmasi.
