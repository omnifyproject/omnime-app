enum DownloadStatus {
  downloading,
  paused,
  completed;

  static DownloadStatus fromName(String? raw) {
    for (final v in values) {
      if (v.name == raw) return v;
    }
    return DownloadStatus.paused;
  }
}

/// Persistent offline download queue & library entry for `20 / Daftar Unduhan`.
class DownloadItem {
  const DownloadItem({
    required this.id,
    required this.animeId,
    required this.animeTitle,
    required this.episodeNumber,
    required this.qualityLabel,
    required this.totalMb,
    required this.downloadedMb,
    required this.status,
    required this.createdAtMs,
    this.posterUrl,
    this.assetPoster,
    this.localFilePath,
  });

  final String id;
  final String animeId;
  final String animeTitle;
  final int episodeNumber;
  final String qualityLabel;
  final double totalMb;
  final double downloadedMb;
  final DownloadStatus status;
  final int createdAtMs;
  final String? posterUrl;
  final String? assetPoster;
  final String? localFilePath;

  double get progress =>
      totalMb <= 0 ? 0.0 : (downloadedMb / totalMb).clamp(0.0, 1.0);

  int get progressPercent => (progress * 100).round().clamp(0, 100);

  int get estimatedSecondsRemaining {
    final remainingMb = (totalMb - downloadedMb).clamp(0.0, totalMb);
    if (remainingMb <= 0) return 0;
    return (remainingMb / 4.8).ceil().clamp(1, 999);
  }

  DownloadItem copyWith({
    double? downloadedMb,
    DownloadStatus? status,
    String? localFilePath,
  }) {
    return DownloadItem(
      id: id,
      animeId: animeId,
      animeTitle: animeTitle,
      episodeNumber: episodeNumber,
      qualityLabel: qualityLabel,
      totalMb: totalMb,
      downloadedMb: downloadedMb ?? this.downloadedMb,
      status: status ?? this.status,
      createdAtMs: createdAtMs,
      posterUrl: posterUrl,
      assetPoster: assetPoster,
      localFilePath: localFilePath ?? this.localFilePath,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'anime_id': animeId,
      'anime_title': animeTitle,
      'episode_number': episodeNumber,
      'quality_label': qualityLabel,
      'total_mb': totalMb,
      'downloaded_mb': downloadedMb,
      'status': status.name,
      'created_at_ms': createdAtMs,
      'poster_url': posterUrl,
      'asset_poster': assetPoster,
      'local_file_path': localFilePath,
    };
  }

  factory DownloadItem.fromJson(Map<String, dynamic> json) {
    return DownloadItem(
      id: (json['id'] ?? '').toString(),
      animeId: (json['anime_id'] ?? '').toString(),
      animeTitle: (json['anime_title'] ?? '').toString(),
      episodeNumber: (json['episode_number'] as num?)?.toInt() ?? 1,
      qualityLabel: (json['quality_label'] ?? '720p HD').toString(),
      totalMb: (json['total_mb'] as num?)?.toDouble() ?? 180.0,
      downloadedMb: (json['downloaded_mb'] as num?)?.toDouble() ?? 0.0,
      status: DownloadStatus.fromName(json['status']?.toString()),
      createdAtMs: (json['created_at_ms'] as num?)?.toInt() ?? 0,
      posterUrl: json['poster_url']?.toString(),
      assetPoster: json['asset_poster']?.toString(),
      localFilePath: json['local_file_path']?.toString(),
    );
  }
}

/// Formats megabytes into clean Indonesian storage strings (`0 MB`, `142 MB`, `1.84 GB`).
String formatDownloadSizeMb(double mb) {
  if (mb <= 0.01) return '0 MB';
  if (mb >= 1024.0) {
    return '${(mb / 1024.0).toStringAsFixed(2)} GB';
  }
  return '${mb.round()} MB';
}
