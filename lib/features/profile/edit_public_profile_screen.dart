import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/data/public_profile_repository.dart';
import '../../core/models/public_profile_models.dart';
import '../../core/models/user_profile_models.dart';
import '../../core/theme/omnime_colors.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/omnime_artwork.dart';
import '../../core/widgets/omnime_shimmer.dart';
import '../../core/widgets/omnime_toast.dart';
import '../streak/models/mission_models.dart';
import '../streak/providers/streak_providers.dart';
import '../streak/widgets/community.dart' show ice, ink, muted;
import 'providers/profile_providers.dart';
import 'providers/public_profile_providers.dart';
import 'widgets/profile_image_crop_editor.dart';

class EditPublicProfileScreen extends ConsumerStatefulWidget {
  const EditPublicProfileScreen({super.key});

  @override
  ConsumerState<EditPublicProfileScreen> createState() =>
      _EditPublicProfileScreenState();
}

class _EditPublicProfileScreenState
    extends ConsumerState<EditPublicProfileScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _bioController = TextEditingController();

  bool _initialized = false;
  String? _uid;
  String _fallbackName = 'Pengguna Omnime';
  String? _googleAvatarUrl;
  PublicProfile? _initialProfile;

  String _bannerRef = kDefaultBannerRef;
  String? _avatarUrl;
  bool _isPublic = false;
  List<FavoriteAnimePick> _picks = <FavoriteAnimePick>[];

  Uint8List? _pendingBannerBytes;
  Uint8List? _pendingBannerSource;
  bool _deleteRemoteBanner = false;
  Uint8List? _pendingAvatarBytes;
  Uint8List? _pendingAvatarSource;
  bool _deleteRemoteAvatar = false;

  String? _pickingKind;
  bool _saving = false;
  String? _errorMessage;

  bool get _pickingBanner => _pickingKind == 'banner';
  bool get _pickingAvatar => _pickingKind == 'avatar';
  bool get _busy => _saving || _pickingKind != null;

  void _initFromProfile(PublicProfile? existing) {
    final user = ref.read(profileUserProvider);
    if (user == null) return;
    if (_initialized && _uid == user.uid) return;
    if (_initialized && _uid != user.uid) {
      _pendingBannerBytes = null;
      _pendingBannerSource = null;
      _deleteRemoteBanner = false;
      _pendingAvatarBytes = null;
      _pendingAvatarSource = null;
      _deleteRemoteAvatar = false;
      _errorMessage = null;
    }
    final stats = ref.read(userProfileStatsProvider).valueOrNull;

    _uid = user.uid;
    _fallbackName = resolveProfileDisplayName(
      authName: user.displayName,
      statsName: stats?.displayName,
    );
    _googleAvatarUrl = sanitizePublicHttpsUrl(
      normalizeGooglePhotoUrl(user.photoURL ?? stats?.photoUrl),
    );
    _initialProfile = existing;

    final draft = buildDraftPublicProfile(
      uid: user.uid,
      fallbackDisplayName: _fallbackName,
      fallbackAvatarUrl: _googleAvatarUrl,
      existing: existing,
    );
    _nameController.text = draft.displayName;
    _bioController.text = draft.bio;
    _bannerRef = draft.bannerRef;
    _avatarUrl = draft.avatarUrl ?? _googleAvatarUrl;
    _isPublic = draft.isPublic;
    _picks = List<FavoriteAnimePick>.from(draft.favoritePicks);
    _initialized = true;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  bool get _isCustomR2Avatar =>
      PublicProfileRepository.isManagedAvatarUrl(_avatarUrl);

  Future<void> _pickBanner() => _pickAndCropMedia(isBanner: true);

  Future<void> _pickAvatar() => _pickAndCropMedia(isBanner: false);

  Future<void> _reCropBanner() async {
    final source = _pendingBannerSource;
    if (_busy || source == null) return;
    await _cropAndCompress(source, isBanner: true);
  }

  Future<void> _reCropAvatar() async {
    final source = _pendingAvatarSource;
    if (_busy || source == null) return;
    await _cropAndCompress(source, isBanner: false);
  }

  Future<void> _pickAndCropMedia({required bool isBanner}) async {
    if (_busy) return;
    HapticFeedback.lightImpact();
    setState(() {
      _pickingKind = isBanner ? 'banner' : 'avatar';
      _errorMessage = null;
    });
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: isBanner ? 1920 : 1280,
        maxHeight: isBanner ? 1920 : 1280,
        requestFullMetadata: false,
      );
      if (picked == null) return;
      final source = await picked.readAsBytes();
      if (!mounted) return;
      await _cropAndCompress(source, isBanner: isBanner, alreadyBusy: true);
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Tidak bisa membuka galeri foto.');
      }
    } finally {
      if (mounted) {
        setState(() => _pickingKind = null);
      }
    }
  }

  Future<void> _cropAndCompress(
    Uint8List source, {
    required bool isBanner,
    bool alreadyBusy = false,
  }) async {
    if (!alreadyBusy) {
      setState(() {
        _pickingKind = isBanner ? 'banner' : 'avatar';
        _errorMessage = null;
      });
    }
    try {
      final cropped = await showProfileImageCropEditor(
        context,
        sourceBytes: source,
        isCircle: !isBanner,
        outputWidth: isBanner ? 1280 : 512,
        outputHeight: isBanner ? 720 : 512,
        title: isBanner ? 'Atur Banner' : 'Atur Foto Profil',
      );
      if (cropped == null || !mounted) return;

      final label = isBanner ? 'banner' : 'foto profil';
      final maxBytes = isBanner
          ? PublicProfileRepository.maxBannerBytes
          : PublicProfileRepository.maxAvatarBytes;
      final limitText = isBanner ? '500 KB' : '150 KB';

      Uint8List? out = await _compressWebp(
        cropped,
        isBanner ? 1280 : 512,
        isBanner ? 720 : 512,
        isBanner ? 78 : 80,
      );
      if (out != null && out.lengthInBytes > maxBytes) {
        out = await _compressWebp(
          cropped,
          isBanner ? 1024 : 384,
          isBanner ? 576 : 384,
          isBanner ? 60 : 62,
        );
      }
      if (!mounted) return;
      if (out == null || !PublicProfileRepository.isValidWebp(out)) {
        setState(() => _errorMessage = 'Gagal mengonversi $label ke WebP.');
        return;
      }
      if (out.lengthInBytes > maxBytes) {
        setState(
          () => _errorMessage = 'Ukuran $label masih di atas $limitText.',
        );
        return;
      }
      setState(() {
        if (isBanner) {
          _pendingBannerSource = source;
          _pendingBannerBytes = out;
          _deleteRemoteBanner = false;
        } else {
          _pendingAvatarSource = source;
          _pendingAvatarBytes = out;
          _deleteRemoteAvatar = false;
        }
      });
    } catch (_) {
      if (mounted) {
        final label = isBanner ? 'banner' : 'foto profil';
        setState(() => _errorMessage = 'Gagal memproses $label.');
      }
    } finally {
      if (!alreadyBusy && mounted) {
        setState(() => _pickingKind = null);
      }
    }
  }

  Future<Uint8List?> _compressWebp(
    Uint8List source,
    int minWidth,
    int minHeight,
    int quality,
  ) {
    return FlutterImageCompress.compressWithList(
      source,
      minWidth: minWidth,
      minHeight: minHeight,
      quality: quality,
      format: CompressFormat.webp,
    );
  }

  void _selectPreset(BannerPreset preset) {
    HapticFeedback.selectionClick();
    setState(() {
      _pendingBannerBytes = null;
      _pendingBannerSource = null;
      _errorMessage = null;
      if (_bannerRef.startsWith('https://')) {
        _deleteRemoteBanner = true;
      }
      _bannerRef = preset.ref;
    });
  }

  void _resetCustomAvatar() {
    HapticFeedback.selectionClick();
    setState(() {
      _pendingAvatarBytes = null;
      _pendingAvatarSource = null;
      _errorMessage = null;
      if (_isCustomR2Avatar) {
        _deleteRemoteAvatar = true;
      }
      _avatarUrl = _googleAvatarUrl;
    });
  }

  void _pop() {
    final router = GoRouter.maybeOf(context);
    if (router != null && router.canPop()) {
      router.pop();
    } else {
      Navigator.maybePop(context);
    }
  }

  Future<void> _openFavoritePicker() async {
    if (_picks.length >= 3) {
      setState(() => _errorMessage = 'Maksimal 3 anime favorit.');
      return;
    }
    final saved = ref.read(savedAnimeProvider).valueOrNull ?? const [];
    final history = ref.read(watchHistoryProvider).valueOrNull ?? const [];
    final candidates = <String, FavoriteAnimePick>{};
    for (final s in saved) {
      candidates[s.id] = FavoriteAnimePick(
        animeId: s.id,
        title: s.title,
        posterUrl: s.posterUrl,
      );
    }
    for (final h in history) {
      candidates.putIfAbsent(
        h.animeId,
        () => FavoriteAnimePick(
          animeId: h.animeId,
          title: h.title,
          posterUrl: h.posterUrl,
        ),
      );
    }
    final available = candidates.values
        .where((c) => !_picks.any((p) => p.animeId == c.animeId))
        .toList(growable: false);

    if (available.isEmpty) {
      setState(
        () => _errorMessage =
            'Belum ada anime di Tersimpan atau Riwayat untuk dipilih.',
      );
      return;
    }

    final picked = await showOmnimeGlassSheet<FavoriteAnimePick>(
      context: context,
      builder: (sheetContext) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            const OmnimeGlassSheetGrabber(),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: OmnimeGlassSheetHeader(
                title: 'Pilih Anime Favorit',
                subtitle: 'Dari daftar Tersimpan & Riwayat kamu',
                onClose: () => Navigator.of(sheetContext).pop(),
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                itemCount: available.length,
                separatorBuilder: (_, _) =>
                    const Divider(height: 1, color: OmnimeColors.borderSubtle),
                itemBuilder: (_, idx) {
                  final item = available[idx];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 42,
                        height: 58,
                        child: OmnimeArtwork(
                          imageUrl: item.posterUrl,
                          memCacheWidth: OmnimeArtwork.thumbCacheWidth,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                    title: Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: ink(14),
                    ),
                    trailing: const Icon(
                      LucideIcons.plus,
                      size: 18,
                      color: ice,
                    ),
                    onTap: () => Navigator.of(sheetContext).pop(item),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _errorMessage = null;
        _picks.add(picked);
      });
    }
  }

  Future<void> _editPickNote(int index) async {
    final current = _picks[index];
    final result = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (_) => _PickNoteDialog(
        title: current.title,
        initialNote: current.note,
      ),
    );
    if (result != null && mounted) {
      setState(() => _picks[index] = current.copyWith(note: result));
    }
  }

  Future<void> _save() async {
    if (_busy || _uid == null) return;
    final cleanName = _nameController.text.trim();
    if (cleanName.isEmpty) {
      setState(() => _errorMessage = 'Nama tampilan wajib diisi.');
      return;
    }

    HapticFeedback.lightImpact();
    setState(() {
      _saving = true;
      _errorMessage = null;
    });

    try {
      final repo = ref.read(publicProfileRepositoryProvider);
      var nextBannerRef = _bannerRef;
      var nextAvatarUrl = _avatarUrl;
      final deleteBannerAfterSave =
          _deleteRemoteBanner &&
          _pendingBannerBytes == null &&
          repo.isMediaUploadConfigured;
      final deleteAvatarAfterSave =
          _deleteRemoteAvatar &&
          _pendingAvatarBytes == null &&
          repo.isMediaUploadConfigured;

      if (_pendingBannerBytes != null && _initialProfile?.bannerBlocked != true) {
        nextBannerRef = await repo.uploadBannerWebp(_pendingBannerBytes!);
        _bannerRef = nextBannerRef;
        _pendingBannerBytes = null;
        _pendingBannerSource = null;
        _deleteRemoteBanner = false;
      }

      if (_pendingAvatarBytes != null) {
        nextAvatarUrl = await repo.uploadAvatarWebp(_pendingAvatarBytes!);
        _avatarUrl = nextAvatarUrl;
        _pendingAvatarBytes = null;
        _pendingAvatarSource = null;
        _deleteRemoteAvatar = false;
      }

      final payload = buildDraftPublicProfile(
        uid: _uid!,
        fallbackDisplayName: _fallbackName,
        fallbackAvatarUrl: _googleAvatarUrl,
        existing: _initialProfile,
      ).copyWith(
        displayName: cleanName,
        bio: _bioController.text.trim(),
        bannerRef: nextBannerRef,
        avatarUrl: nextAvatarUrl,
        clearAvatarUrl: nextAvatarUrl == null || nextAvatarUrl.isEmpty,
        isPublic: _isPublic,
        favoritePicks: List<FavoriteAnimePick>.unmodifiable(_picks),
      );

      await saveMyPublicProfile(ref, payload);
      if (deleteBannerAfterSave) {
        try {
          await repo.deleteBanner();
        } catch (_) {}
      }
      if (deleteAvatarAfterSave) {
        try {
          await repo.deleteAvatar();
        } catch (_) {}
      }
      ref.read(streakRepositoryProvider).invalidateLeaderboardCache(_uid);
      List<CompletedMissionNotice> freshMissions =
          const <CompletedMissionNotice>[];
      try {
        final missionsNotifier = ref.read(myMissionsProvider.notifier);
        final refreshed = await missionsNotifier.refresh();
        if (refreshed != null) {
          freshMissions = missionsNotifier.claimNotices(refreshed.completedNow);
        }
      } catch (_) {}
      if (!mounted) return;
      _pendingBannerBytes = null;
      _pendingBannerSource = null;
      _pendingAvatarBytes = null;
      _pendingAvatarSource = null;
      _deleteRemoteBanner = false;
      _deleteRemoteAvatar = false;
      if (freshMissions.isNotEmpty) {
        notifyCompletedMissions(context, freshMissions);
      } else {
        showOmnimeToast(
          context,
          message: 'Profil berhasil diperbarui',
          icon: LucideIcons.circle_check,
          tone: OmnimeToastTone.success,
        );
      }
      _pop();
    } on PublicProfileException catch (e) {
      if (mounted) setState(() => _errorMessage = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _errorMessage = 'Gagal menyimpan. Periksa koneksimu.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _buildBannerPreview(bool blocked) {
    if (_pendingBannerBytes != null) {
      return Image.memory(_pendingBannerBytes!, fit: BoxFit.cover);
    }
    if (_bannerRef.startsWith('https://') && !blocked) {
      return CachedNetworkImage(
        imageUrl: _bannerRef,
        fit: BoxFit.cover,
        memCacheWidth: 960,
        errorWidget: (_, _, _) => Image.asset(
          kDefaultBannerAsset,
          fit: BoxFit.cover,
        ),
      );
    }
    return Image.asset(
      resolvePresetBannerAsset(_bannerRef) ?? kDefaultBannerAsset,
      fit: BoxFit.cover,
      cacheWidth: 960,
    );
  }

  Widget _buildAvatarPreview() {
    final initials = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim().characters.take(2).toString().toUpperCase()
        : 'O';
    final fallback = Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          colors: [OmnimeColors.primaryBlue, Color(0xFF0A2A66)],
        ),
      ),
      alignment: Alignment.center,
      child: Text(initials, style: ink(24)),
    );
    if (_pendingAvatarBytes != null) {
      return Image.memory(_pendingAvatarBytes!, fit: BoxFit.cover);
    }
    final url = _avatarUrl?.trim();
    if (url != null && url.startsWith('https://')) {
      return CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        memCacheWidth: 282,
        memCacheHeight: 282,
        placeholder: (_, _) => fallback,
        errorWidget: (_, _, _) => fallback,
      );
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(profileUserProvider);
    final remoteAsync = ref.watch(myPublicProfileProvider);
    final readyToEdit =
        user != null && remoteAsync.hasValue && !remoteAsync.isLoading;
    if (readyToEdit) {
      _initFromProfile(remoteAsync.valueOrNull);
    }
    final uploadEnabled = ref.watch(mediaUploadEnabledProvider);
    final blocked = _initialProfile?.bannerBlocked == true;
    final hasCustomBanner =
        _pendingBannerBytes != null || _bannerRef.startsWith('https://');
    final hasCustomAvatar = _pendingAvatarBytes != null || _isCustomR2Avatar;

    final Widget content;
    if (user == null) {
      content = Center(
        child: Text(
          'Masuk akun untuk mengedit profil.',
          style: ink(14, muted),
        ),
      );
    } else if (!_initialized && remoteAsync.hasError) {
      content = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Gagal memuat data profil saat ini. Coba lagi sebelum menyimpan agar data lama tidak tertimpa.',
                style: ink(14, muted, FontWeight.w400),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: OmnimeColors.primaryBlue,
                  shape: const StadiumBorder(),
                ),
                onPressed: () => ref.invalidate(myPublicProfileProvider),
                child: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    } else if (!_initialized) {
      content = const OmnimeEditProfileSkeleton();
    } else {
      content = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                              SizedBox(
                                height: 196,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Positioned(
                                      top: 0,
                                      left: 0,
                                      right: 0,
                                      height: 152,
                                      child: GestureDetector(
                                        onTap: (uploadEnabled && !blocked)
                                            ? _pickBanner
                                            : null,
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(18),
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              _buildBannerPreview(blocked),
                                              DecoratedBox(
                                                decoration: BoxDecoration(
                                                  gradient: LinearGradient(
                                                    begin: Alignment.topCenter,
                                                    end: Alignment.bottomCenter,
                                                    colors: [
                                                      Colors.black.withValues(alpha: 0.12),
                                                      Colors.black.withValues(alpha: 0.58),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              if (uploadEnabled && !blocked)
                                                Positioned(
                                                  right: 12,
                                                  top: 12,
                                                  child: _BadgePill(
                                                    icon: _pickingBanner
                                                        ? null
                                                        : LucideIcons.camera,
                                                    loading: _pickingBanner,
                                                    label: 'Ganti banner',
                                                  ),
                                                ),
                                              if (_pendingBannerBytes != null)
                                                Positioned(
                                                  left: 12,
                                                  top: 12,
                                                  child: _BadgePill(
                                                    label:
                                                        '${(_pendingBannerBytes!.lengthInBytes / 1024).round()} KB',
                                                    accent: true,
                                                  ),
                                                ),
                                              if (_pendingBannerSource != null)
                                                Positioned(
                                                  right: 12,
                                                  bottom: 12,
                                                  child: GestureDetector(
                                                    onTap: _busy
                                                        ? null
                                                        : _reCropBanner,
                                                    child: const _BadgePill(
                                                      icon: LucideIcons.crop,
                                                      label: 'Atur posisi',
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: 16,
                                      bottom: 0,
                                      child: GestureDetector(
                                        onTap: uploadEnabled ? _pickAvatar : null,
                                        child: Stack(
                                          clipBehavior: Clip.none,
                                          children: [
                                            Container(
                                              width: 88,
                                              height: 88,
                                              padding: const EdgeInsets.all(3),
                                              decoration: const BoxDecoration(
                                                color: OmnimeColors.obsidian,
                                                shape: BoxShape.circle,
                                              ),
                                              child: ClipOval(
                                                child: _buildAvatarPreview(),
                                              ),
                                            ),
                                            if (uploadEnabled)
                                              Positioned(
                                                right: 0,
                                                bottom: 2,
                                                child: Container(
                                                  width: 30,
                                                  height: 30,
                                                  decoration: BoxDecoration(
                                                    color: OmnimeColors.primaryBlue,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color: OmnimeColors.obsidian,
                                                      width: 2.2,
                                                    ),
                                                  ),
                                                  child: _pickingAvatar
                                                      ? const Padding(
                                                          padding: EdgeInsets.all(6),
                                                          child: CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                            color: Colors.white,
                                                          ),
                                                        )
                                                      : const Icon(
                                                          LucideIcons.camera,
                                                          size: 14,
                                                          color: Colors.white,
                                                        ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (hasCustomBanner || hasCustomAvatar)
                                      Positioned(
                                        right: 0,
                                        bottom: 4,
                                        child: Wrap(
                                          spacing: 6,
                                          children: [
                                            if (_pendingAvatarSource != null)
                                              TextButton(
                                                onPressed: _busy
                                                    ? null
                                                    : _reCropAvatar,
                                                child: Text(
                                                  'Atur foto',
                                                  style: ink(12, ice),
                                                ),
                                              ),
                                            if (hasCustomAvatar)
                                              TextButton(
                                                onPressed: _busy
                                                    ? null
                                                    : _resetCustomAvatar,
                                                child: Text(
                                                  'Reset foto',
                                                  style: ink(12, muted),
                                                ),
                                              ),
                                            if (hasCustomBanner)
                                              TextButton(
                                                onPressed: _busy
                                                    ? null
                                                    : () => _selectPreset(
                                                        kBannerPresets.first,
                                                      ),
                                                child: Text(
                                                  'Reset banner',
                                                  style: ink(
                                                    12,
                                                    OmnimeColors.dangerText,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (blocked) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Banner kustom sebelumnya disembunyikan oleh moderator.',
                                  style: ink(
                                    12,
                                    OmnimeColors.warningAmber,
                                    FontWeight.w400,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              Text('Preset Banner', style: ink(13, muted)),
                              const SizedBox(height: 8),
                              SizedBox(
                                height: 60,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: kBannerPresets.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (_, idx) {
                                    final preset = kBannerPresets[idx];
                                    final selected =
                                        _pendingBannerBytes == null &&
                                        _bannerRef == preset.ref;
                                    return Semantics(
                                      button: true,
                                      selected: selected,
                                      label: preset.label,
                                      child: GestureDetector(
                                        onTap: _busy
                                            ? null
                                            : () => _selectPreset(preset),
                                        child: AnimatedContainer(
                                          duration: const Duration(milliseconds: 160),
                                          width: 96,
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(
                                              color: selected
                                                  ? OmnimeColors.primaryBlue
                                                  : Colors.white12,
                                              width: selected ? 2.2 : 1,
                                            ),
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(8),
                                            child: Image.asset(
                                              preset.assetPath,
                                              fit: BoxFit.cover,
                                              cacheWidth: 260,
                                              excludeFromSemantics: true,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                              const SizedBox(height: 20),
                              Text('Nama Tampilan', style: ink(13, muted)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _nameController,
                                enabled: !_busy,
                                maxLength: 40,
                                style: ink(14, Colors.white, FontWeight.w500),
                                decoration: _fieldDecoration(
                                  'Nama yang tampil di profil publik',
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text('Bio', style: ink(13, muted)),
                              const SizedBox(height: 6),
                              TextField(
                                controller: _bioController,
                                enabled: !_busy,
                                maxLength: 160,
                                maxLines: 3,
                                style: ink(14, Colors.white, FontWeight.w400),
                                decoration: _fieldDecoration(
                                  'Ceritakan singkat selera animemu',
                                ),
                              ),
                              const SizedBox(height: 10),
                              Material(
                                color: OmnimeColors.surfaceCard,
                                clipBehavior: Clip.antiAlias,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                  side: const BorderSide(
                                    color: OmnimeColors.borderSubtle,
                                  ),
                                ),
                                child: SwitchListTile.adaptive(
                                  value: _isPublic,
                                  onChanged: _busy
                                      ? null
                                      : (v) => setState(() => _isPublic = v),
                                  activeThumbColor: OmnimeColors.primaryBlue,
                                  title: Text('Profil Publik', style: ink(14)),
                                  subtitle: Text(
                                    _isPublic
                                        ? 'Dapat dilihat pengguna lain (email tetap privat)'
                                        : 'Profil disembunyikan dari pengguna lain',
                                    style: ink(12, muted, FontWeight.w400),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Anime Favorit (${_picks.length}/3)',
                                      style: ink(14),
                                    ),
                                  ),
                                  if (_picks.length < 3)
                                    TextButton.icon(
                                      onPressed:
                                          _busy ? null : _openFavoritePicker,
                                      icon: const Icon(
                                        LucideIcons.plus,
                                        size: 15,
                                        color: ice,
                                      ),
                                      label: Text('Tambah', style: ink(13, ice)),
                                    ),
                                ],
                              ),
                              if (_picks.isEmpty)
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: OmnimeColors.surfaceCard,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: OmnimeColors.borderSubtle,
                                    ),
                                  ),
                                  child: Text(
                                    'Pilih hingga 3 anime favorit untuk ditampilkan di profil publik.',
                                    style: ink(13, muted, FontWeight.w400),
                                  ),
                                )
                              else
                                for (final (i, pick) in _picks.indexed)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: OmnimeColors.surfaceCard,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: OmnimeColors.borderSubtle,
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(8),
                                          child: SizedBox(
                                            width: 40,
                                            height: 54,
                                            child: OmnimeArtwork(
                                              imageUrl: pick.posterUrl,
                                              memCacheWidth: OmnimeArtwork.thumbCacheWidth,
                                              fit: BoxFit.cover,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                pick.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: ink(13.5),
                                              ),
                                              Text(
                                                pick.note.isEmpty
                                                    ? 'Tambah catatan singkat'
                                                    : pick.note,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: ink(
                                                  12,
                                                  muted,
                                                  FontWeight.w400,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Edit catatan',
                                          onPressed: _busy
                                              ? null
                                              : () => _editPickNote(i),
                                          icon: const Icon(
                                            LucideIcons.pencil,
                                            size: 16,
                                            color: ice,
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Hapus favorit',
                                          onPressed: _busy
                                              ? null
                                              : () => setState(
                                                    () => _picks.removeAt(i),
                                                  ),
                                          icon: const Icon(
                                            LucideIcons.x,
                                            size: 17,
                                            color: OmnimeColors.dangerText,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              if (_errorMessage != null) ...[
                                const SizedBox(height: 12),
                                Text(
                                  _errorMessage!,
                                  style: ink(
                                    13,
                                    OmnimeColors.dangerText,
                                    FontWeight.w500,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
      );
    }

    return PopScope(
      canPop: !_saving,
      child: Scaffold(
      backgroundColor: OmnimeColors.obsidian,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Kembali',
                    onPressed: _saving ? null : _pop,
                    padding: const EdgeInsets.all(5),
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    icon: const SizedBox.square(
                      dimension: 38,
                      child: LiquidGlassSurface(
                        showShadow: false,
                        blurSigma: 8,
                        tintAlpha: .28,
                        borderWidth: 1.1,
                        child: Center(
                          child: Icon(
                            LucideIcons.chevron_left,
                            size: 19,
                            color: OmnimeColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Edit Profil',
                      style: ink(20, Colors.white, FontWeight.w700),
                    ),
                  ),
                  FilledButton(
                    onPressed: _busy || !_initialized || _uid == null ? null : _save,
                    style: FilledButton.styleFrom(
                      backgroundColor: OmnimeColors.primaryBlue,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(86, 38),
                      shape: const StadiumBorder(),
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Simpan',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                  ),
                ],
              ),
            ),
            Expanded(child: content),
          ],
        ),
      ),
    ),
    );
  }

  InputDecoration _fieldDecoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: ink(13, muted, FontWeight.w400),
    filled: true,
    fillColor: OmnimeColors.surfaceCard,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: OmnimeColors.borderSubtle),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: OmnimeColors.borderSubtle),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: OmnimeColors.primaryBlue, width: 1.4),
    ),
  );
}

class _BadgePill extends StatelessWidget {
  const _BadgePill({
    this.icon,
    required this.label,
    this.loading = false,
    this.accent = false,
  });

  final IconData? icon;
  final String label;
  final bool loading;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: accent
            ? OmnimeColors.primaryBlue
            : Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(12),
        border: accent ? null : Border.all(color: Colors.white24, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (loading)
            const SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: Colors.white,
              ),
            )
          else if (icon != null)
            Icon(icon, size: 13, color: Colors.white),
          if (loading || icon != null) const SizedBox(width: 5),
          Text(label, style: ink(11.5, Colors.white, FontWeight.w600)),
        ],
      ),
    );
  }
}

class _PickNoteDialog extends StatefulWidget {
  const _PickNoteDialog({required this.title, required this.initialNote});

  final String title;
  final String initialNote;

  @override
  State<_PickNoteDialog> createState() => _PickNoteDialogState();
}

class _PickNoteDialogState extends State<_PickNoteDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialNote,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: OmnimeColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: OmnimeColors.borderMedium),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: ink(15),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              maxLength: 120,
              maxLines: 3,
              style: ink(14, Colors.white, FontWeight.w400),
              decoration: InputDecoration(
                hintText: 'Catatan singkat kenapa kamu suka anime ini',
                hintStyle: ink(13, muted, FontWeight.w400),
                filled: true,
                fillColor: OmnimeColors.surfaceCard,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: OmnimeColors.borderSubtle,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: OmnimeColors.borderSubtle,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(
                    color: OmnimeColors.primaryBlue,
                    width: 1.4,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('Batal', style: ink(14, muted)),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: OmnimeColors.primaryBlue,
                    shape: const StadiumBorder(),
                  ),
                  onPressed: () =>
                      Navigator.of(context).pop(_controller.text.trim()),
                  child: const Text('Simpan'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
