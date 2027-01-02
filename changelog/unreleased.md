# Unreleased (Omnime App)

### Keamanan & BYO Cloudflare R2 Zero-Domain
- Cloudflare R2 Media Worker (`workers/media-worker/`) kini mendukung mode zero-domain lewat `GET`/`HEAD /media/banners/<id>.webp` dan `/media/avatars/<id>.webp` menggunakan Workers Caching (`MediaOrigin` + `await ctx.cache.purge`), tombol Deploy to Cloudflare, fallback `MEDIA_PUBLIC_BASE_URL` kosong ke `${origin}/media`, penolakan token anonim, validasi `new URL()`, timeout JWKS, serta penutupan `/media/*` saat mode custom domain aktif.
- `EditPublicProfileScreen` memindahkan `deleteBanner`/`deleteAvatar` ke setelah `saveMyPublicProfile` berhasil (mencegah `404` permanen saat DB gagal) dan langsung menyimpan `_bannerRef`/`_avatarUrl` sesudah upload sukses agar retry tidak memicu cooldown `429`.
- `PublicProfileScreen` menyelaraskan hitungan jam nonton dengan `userProfileStatsProvider` agar konsisten dengan halaman Profile.
- `PublicProfileRepository.isManagedAvatarUrl` mengenali path `/media/avatars/` (wajib cocok dengan host `MEDIA_UPLOAD_URL`) sekaligus tetap mendukung `/avatars/` pada custom domain; `sanitizePublicHttpsUrl` menolak backslash `\`.
- Default `public_profiles.is_public` diubah menjadi opt-in `false` di schema SQL baru dan draft klien (baris profil yang sudah `true` tidak berubah).
- Migrasi SQL `20270101001500_media_url_and_policy_cleanup.sql` memperketat `is_allowed_media_url` dan `favorite_picks.poster_url` (menolak `@`, `\`, `[[:cntrl:]]`, port non-443, dan fragment `#`), mengubah policy baca `saved_anime`/`watch_progress`/`watch_history` menjadi `for select`, serta mengekstrak helper `public._grant_streak_milestones`.
- `supabase/schema_all.sql` kini menolak token Firebase anonim (`firebase.sign_in_provider = 'anonymous'`) di `require_watch_identity`, `get_public_user_stats`, dan `get_leaderboard`.
- `MissionsNotifier` dan `MyStreakNotifier` (`refresh`, `recordMinutes`, `restoreStreak`) memakai guard generasi `_gen` untuk mencegah race ABA saat pergantian akun.
- `EditPublicProfileScreen` memakai `context` yang dijaga `mounted` untuk toast simpan profil (menggantikan `rootCtx` di atas `Overlay` yang sebelumnya menelan toast), serta mengganti `DecoratedBox` di sekitar `SwitchListTile.adaptive` dengan `Material`.
