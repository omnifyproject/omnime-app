import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../features/settings/providers/settings_providers.dart';
import '../services/app_update_service.dart';
import '../theme/omnime_colors.dart';
import 'liquid_glass.dart';
import 'omnime_toast.dart';

/// Displays a Liquid Glass bottom sheet showing release notes for the current version.
Future<void> showReleaseNotesSheet(
  BuildContext context, {
  required String version,
  required String notes,
  bool fromCache = false,
}) {
  return showOmnimeGlassSheet<void>(
    context: context,
    builder: (sheetContext) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const OmnimeGlassSheetGrabber(),
            const SizedBox(height: 12),
            OmnimeGlassSheetHeader(
              title: 'Catatan Rilis',
              subtitle: fromCache
                  ? 'Omnime v$version · Tersimpan offline'
                  : 'Omnime v$version',
              onClose: () => Navigator.of(sheetContext).pop(),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 320),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: OmnimeColors.surfaceCard.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
              child: SingleChildScrollView(
                child: Text(
                  notes,
                  style: const TextStyle(
                    color: OmnimeColors.textSecondary,
                    fontSize: 12.5,
                    height: 1.55,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: FilledButton(
                onPressed: () => Navigator.of(sheetContext).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: OmnimeColors.primaryBlue,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                ),
                child: const Text(
                  'Tutup',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Displays a Liquid Glass bottom sheet summarizing a newer GitHub Release.
Future<void> showAppUpdateSheet(
  BuildContext context, {
  required AppUpdateInfo info,
  bool allowSkip = true,
}) {
  return showOmnimeGlassSheet<void>(
    context: context,
    builder: (sheetContext) {
      final sizeLabel = info.formattedApkSize;
      final buttonLabel = info.isDirectApk
          ? (sizeLabel != null
              ? 'Unduh Pembaruan ($sizeLabel)'
              : 'Unduh APK Terbaru')
          : 'Buka Halaman Rilis';

      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const OmnimeGlassSheetGrabber(),
            const SizedBox(height: 12),
            OmnimeGlassSheetHeader(
              title: 'Pembaruan Tersedia',
              subtitle: 'v${info.currentVersion}  →  v${info.latestVersion}',
              onClose: () => Navigator.of(sheetContext).pop(),
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 240),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: OmnimeColors.surfaceCard.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                ),
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: OmnimeColors.primaryBlue
                                .withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: OmnimeColors.accentBlue
                                  .withValues(alpha: 0.45),
                            ),
                          ),
                          child: Text(
                            info.tagName,
                            style: const TextStyle(
                              color: OmnimeColors.accentBlue,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (info.apkFileName != null) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              info.apkFileName!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: OmnimeColors.textMuted,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      info.releaseNotes,
                      style: const TextStyle(
                        color: OmnimeColors.textSecondary,
                        fontSize: 12.5,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                onPressed: () async {
                  HapticFeedback.lightImpact();
                  final ok = await openExternalHttpsUrl(info.downloadUrl);
                  if (sheetContext.mounted) {
                    Navigator.of(sheetContext).pop();
                  }
                  if (!ok && context.mounted) {
                    showOmnimeToast(
                      context,
                      message: 'Gagal membuka tautan unduhan',
                      icon: LucideIcons.circle_alert,
                      tone: OmnimeToastTone.error,
                    );
                  }
                },
                style: FilledButton.styleFrom(
                  backgroundColor: OmnimeColors.primaryBlue,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(LucideIcons.download, size: 17),
                label: Text(
                  buttonLabel,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            if (allowSkip) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () async {
                        HapticFeedback.selectionClick();
                        await AppUpdateService.skipVersionTag(info.tagName);
                        if (sheetContext.mounted) {
                          Navigator.of(sheetContext).pop();
                        }
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: OmnimeColors.textMuted,
                      ),
                      child: const Text(
                        'Lewati versi ini',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ),
                  Expanded(
                    child: TextButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        Navigator.of(sheetContext).pop();
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: OmnimeColors.textSecondary,
                      ),
                      child: const Text(
                        'Ingatkan nanti',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    },
  );
}
