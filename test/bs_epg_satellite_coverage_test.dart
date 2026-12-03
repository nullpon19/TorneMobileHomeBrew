/// Regression coverage for BS EPG service version table gaps and missing EIT.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/core/core.dart';

Channel bs(int sid, {int tsid = 0x4422, int serviceType = 1}) => Channel(
  broadcastingType: 3,
  networkId: 4,
  transportStreamId: tsid,
  serviceId: sid,
  serviceType: serviceType,
  channelNumber: sid,
  serviceName: 'BS $sid',
);

List<int> _packedRecord(
  int networkId,
  int tsid,
  int sid,
  int flags,
) {
  final blockCount =
      ((flags & epgVersionBasicFlag != 0) ? 1 : 0) +
      ((flags & epgVersionExtendedFlag != 0) ? 1 : 0);
  final trailer = (flags & epgVersionCsFlag != 0) ? epgVersionCsTrailerSize : 0;
  return [
    networkId >> 8,
    networkId & 0xff,
    tsid >> 8,
    tsid & 0xff,
    sid >> 8,
    sid & 0xff,
    flags >> 8,
    flags & 0xff,
    ...List<int>.filled(epgVersionBlockSize * blockCount + trailer, 0),
  ];
}

List<int> _packedTable(List<List<int>> records, {int declaredCount = 0}) {
  final header = List<int>.filled(epgVersionTableHeaderSize, 0);
  header[epgVersionTableCountOffset] = (declaredCount >> 8) & 0xff;
  header[epgVersionTableCountOffset + 1] = declaredCount & 0xff;
  return [
    ...header,
    for (final r in records) ...r,
    ...List<int>.filled(8, 0),
  ];
}

void main() {
  test('flags-driven walker handles variable-length BS/CS records and gaps', () {
    final table = _packedTable([
      _packedRecord(4, 0x4422, 193, 0xc000), // 144B basic+extended
      _packedRecord(4, 0x4422, 240, 0x0000), // 8B empty gap (no EPG)
      _packedRecord(4, 0x4422, 244, 0x8000), // 76B basic-only
      _packedRecord(4, 0x4422, 999, 0xc000), // not in channelListGet
      _packedRecord(4, 0x4422, 191, 0xa000), // 80B CS form (requests both)
    ], declaredCount: 5);
    final channels = [bs(191), bs(193), bs(244), bs(245)];
    final refs = parseSatelliteEpgVersionServices(table, channels);
    expect(refs, const [
      EpgServiceRef(4, 0x4422, 193, hasBasic: true, hasExtended: true),
      EpgServiceRef(4, 0x4422, 244, hasBasic: true, hasExtended: false),
      EpgServiceRef(4, 0x4422, 191, hasBasic: true, hasExtended: true),
    ]);
    final body = buildEpgGetBody(refs);
    expect(body.length, 8 + 24 * 3);
    // 2nd record (244) only has basic bitmap set; extended bitmap is zeroed.
    expect(body.sublist(8 + 24 + 8, 8 + 24 + 16), List.filled(8, 0xff));
    expect(body.sublist(8 + 24 + 16, 8 + 24 + 24), List.filled(8, 0x00));
  });

  test('BS/CS all channel columns stay visible, while terrestrial is unchanged', () {
    final channels = [bs(191), bs(192), bs(193), bs(244)];
    final original = EpgGuide(broadcastingType: 3, services: [
      EpgServiceGuide(channel: channels.first, events: const []),
    ]);
    final completed = completeBsEpgGuide(original, channels);
    expect(completed.services.map((s) => s.channel.serviceId),
        [191, 192, 193, 244]);
    expect(completed.eventCount, 0);
    expect(completed.services[2].events, isEmpty);
    expect(completed.services[3].events, isEmpty);

    final csChannels = [
      const Channel(
        broadcastingType: 4,
        networkId: 7,
        transportStreamId: 0x7010,
        serviceId: 333,
        serviceType: 1,
        channelNumber: 333,
        serviceName: 'CS 333',
      ),
    ];
    final csCompleted = completeSatelliteEpgGuide(
      const EpgGuide(broadcastingType: 4, services: []),
      csChannels,
    );
    expect(csCompleted.services.map((s) => s.channel.serviceId), [333]);
  });

  test('terrestrial guide is unchanged by the BS/CS coverage helper', () {
    final original = EpgGuide(broadcastingType: 2, services: const []);
    expect(identical(completeBsEpgGuide(original, [bs(193)]), original), isTrue);
  });

  test('BS scanner ignores data services (serviceType 192)', () {
    final table = _packedTable([
      _packedRecord(4, 0x4422, 193, 0xc000),
      _packedRecord(4, 0x4422, 244, 0xa000),
    ]);
    final result = parseSatelliteEpgVersionServices(
        table, [bs(193, serviceType: 192), bs(244)]);
    expect(result, const [EpgServiceRef(4, 0x4422, 244)]);
  });
}
