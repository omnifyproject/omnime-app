# Omnime Media Worker (BYO Cloudflare R2)

Template Worker untuk upload, hapus, dan penyajian banner serta foto profil WebP statis ke Cloudflare R2 milik masing-masing developer tanpa VPS.

[![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/omnifyproject/omnime-app/tree/main/workers/media-worker)

Folder `workers/media-worker` masuk ke branch `main` saat rilis stabil `v1.1.0`. Selama pra-rilis, ganti `main` pada URL tombol di atas dengan `fix/high-priority-hardening`.

## Mode Penyajian
- **Zero-domain (default)**: jangan tambahkan `MEDIA_PUBLIC_BASE_URL`. Worker menyajikan gambar lewat `GET` / `HEAD /media/banners/{uid}.webp` dan `/media/avatars/{uid}.webp` melalui entrypoint `MediaOrigin` dengan Workers Caching (`max-age=300, s-maxage=300`, `ETag`, `Cache-Tag`). `POST` dan `DELETE` memanggil `await ctx.cache.purge({ tags })`.
- **Custom Domain (opsional, disarankan saat trafik tinggi)**: tambahkan `MEDIA_PUBLIC_BASE_URL = "https://media.domainkamu.com"` pada **Variables and Secrets** Worker (setelah terhubung ke bucket R2). File memakai `Cache-Control: public, max-age=31536000, immutable` dengan query `?v=<ts>`, `/media/*` otomatis mengembalikan `404`, dan baca gambar tidak memakai kuota request Worker.

Upload dan hapus (`POST`/`DELETE /banner` maks. 500 KB, `/avatar` maks. 150 KB) wajib membawa Firebase ID Token (`RS256` non-anonim), hanya menerima WebP statis (maks. 2048px), memakai rate limiter fail-closed (2 req/10 detik), cooldown 10 detik per user pada `POST`, lalu menimpa objek lama agar tidak meninggalkan file yatim.

## Setup Zero-Domain (4 Langkah)
1. Aktifkan R2 di Cloudflare Dashboard (bucket dibuat otomatis saat deploy, atau sesuaikan `bucket_name` di `wrangler.toml`).
2. Klik tombol **Deploy to Cloudflare** di atas, lalu isi `FIREBASE_PROJECT_ID` dengan Firebase Project ID milikmu.
3. Pada Supabase SQL Editor, daftarkan hostname Worker (`<nama>.<akun>.workers.dev`) ke `public.app_media_config`:
   ```sql
   update public.app_media_config
   set allowed_media_hosts = array['nama-worker.akun.workers.dev']
   where id = 1;
   ```
4. Build Flutter dengan URL Worker kamu:
   ```bash
   --dart-define=MEDIA_UPLOAD_URL=https://nama-worker.akun.workers.dev
   ```

Kosongkan `MEDIA_UPLOAD_URL` jika tidak memakai upload galeri; aplikasi tetap memakai preset banner bawaan.

## Batas `*.workers.dev` Tanpa WAF
WAF Custom Rules hanya aktif pada custom domain (zone), bukan `*.workers.dev`. Pada plan Workers Free, cache hit Workers Caching tetap dihitung ke kuota `100.000 request/hari`, meskipun menghemat batas CPU `10 ms` dan kuota baca R2 Class B (`10 juta read/bulan`). Saat trafik aplikasi membesar, hubungkan R2 Custom Domain dan tambahkan WAF Custom Rule pada zone domain tersebut.

## Runbook Moderasi Banner
Saat admin mengubah `public.public_profiles.banner_blocked = true`, RPC otomatis menyembunyikan URL banner dan menampilkan `preset:c_3` di aplikasi.

- **Mode zero-domain**: hapus atau timpa `banners/{uid}.webp` di R2; cache Worker akan kedaluwarsa maksimal 5 menit (atau langsung terhapus bila `DELETE /banner` dijalankan).
- **Mode custom domain**: catat URL penuh (`https://media.domainkamu.com/banners/{uid}.webp?v=<ts>`), hapus objek di R2, lalu jalankan Custom Purge pada Cloudflare Dashboard untuk URL penuh tersebut.
