# Omnime Media Worker (Template BYO Cloudflare R2)

Worker write-only untuk upload dan hapus banner serta foto profil ke Cloudflare R2 milik masing-masing developer tanpa VPS.

- Upload dan hapus lewat Worker: `POST /banner` atau `DELETE /banner` (maks. 500 KB), serta `POST /avatar` atau `DELETE /avatar` (maks. 150 KB). Setiap request wajib membawa Firebase ID Token (`RS256`), hanya menerima WebP statis, memakai cooldown 10 detik per user, dan menimpa `banners/{uid}.webp` atau `avatars/{uid}.webp` agar tidak ada file yatim.
- Baca gambar (`GET`) langsung lewat R2 Custom Domain (`https://media.domainkamu.com/banners/{uid}.webp?v=...` dan `/avatars/{uid}.webp?v=...`), jadi tidak memakai kuota request Worker dan langsung di-cache CDN Cloudflare.

## Setup 1x (Akun Cloudflare Sendiri)
1. Aktifkan R2 di Cloudflare Dashboard dan buat bucket baru (mis. `omnime-media`).
2. Hubungkan Custom Domain ke bucket tersebut (mis. `media.domainkamu.com`). Hindari `pub-*.r2.dev` di produksi karena dibatasi rate limit.
3. Ubah nilai di `wrangler.toml`:
   - `bucket_name` = nama bucket R2 kamu
   - `FIREBASE_PROJECT_ID` = Firebase Project ID kamu
   - `MEDIA_PUBLIC_BASE_URL` = custom domain R2 kamu (`https://media.domainkamu.com`)
4. Deploy Worker (`npx wrangler deploy`) dan sambungkan domain Worker (mis. `upload.domainkamu.com`).
5. Pada Supabase, jalankan migrasi `supabase/migrations/20270101000200_public_profiles_url_hosts.sql` lalu daftarkan host domain R2 kamu di `public.app_media_config`.
6. Tambahkan argumen berikut saat build Flutter:
   ```bash
   --dart-define=MEDIA_UPLOAD_URL=https://upload.domainkamu.com
   ```

Kosongkan `MEDIA_UPLOAD_URL` jika tidak memakai upload galeri; aplikasi tetap memakai preset banner bawaan.
