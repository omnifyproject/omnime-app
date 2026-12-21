import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/features/downloads/models/hls_download_estimate.dart';
import 'package:omnime/features/player/models/stream_models.dart';

void main() {
  for (final attrs in [
    'BANDWIDTH=2500000,RESOLUTION=1280x720',
    'RESOLUTION=1280x720,BANDWIDTH=2500000',
    'CODECS="avc1.4d401f,mp4a.40.2",BANDWIDTH=2500000,RESOLUTION=1280x720',
  ]) {
    test('matches 720p peak in $attrs', () {
      const other =
          '#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=4500000,RESOLUTION=1920x1080\nhi.m3u8';
      final playlist = '$other\n#EXT-X-STREAM-INF:$attrs\nlo.m3u8';
      expect(
        estimateHlsBytes(playlist, '720p', durationSeconds: 720),
        950000 * 720 ~/ 8,
      );
      expect(estimateHlsBytes(playlist, '480p', durationSeconds: 720), isNull);
      expect(estimateHlsBytes(playlist, '720p'), isNull);
    });
  }
  test('average beats peak and EXTINF beats guessed episode length', () {
    const master =
        '#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=1600000,RESOLUTION=1280x720,BANDWIDTH=5000000\na.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=9900000,RESOLUTION=1280x720\nb.m3u8';
    expect(
      estimateHlsBytes(master, '720p', durationSeconds: 2880),
      1600000 * 2880 ~/ 8,
    );
    expect(
      estimateHlsBytes(
        '$master\n#EXTINF:29.5,\na.ts\n#EXTINF:30.5,\nb.ts',
        '720p',
        durationSeconds: 720,
      ),
      1600000 * 60 ~/ 8,
    );
    expect(estimateHlsBytes('#EXTINF:60,\na.ts', '720p'), isNull);
    expect(
      estimateHlsBytes(
        '#EXT-X-STREAM-INF:CODECS="a,BANDWIDTH=9000000,x",RESOLUTION=1280x720',
        '720p',
        durationSeconds: 720,
      ),
      isNull,
    );
  });
  test('API sizes prefill without synthetic duration or losing provenance', () {
    EpisodeStreamData parse(bool estimated) => EpisodeStreamData.fromJson({
      'streams': [
        {
          'url': 'https://example.org/a.m3u8',
          'quality': '720p',
          'type': 'hls',
          'size_bytes': 2097152,
          'size_estimated': estimated,
        },
      ],
    }, episodeId: 'e');
    expect(parse(false).reportedDurationSeconds, isNull);
    expect(parse(false).servers.single.knownSizeMb, 2);
    expect(parse(false).servers.single.sizeEstimated, isFalse);
    expect(parse(true).servers.single.sizeEstimated, isTrue);
  });
}
