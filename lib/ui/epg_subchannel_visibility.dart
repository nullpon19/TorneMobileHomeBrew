/// Applies the existing EPG subchannel switch to terrestrial and BS guides,
/// and to the live channel list (plan 95: the same switch, no new setting).
///
/// Terrestrial channels use the original per-transport-stream heuristic.
/// BS channels use explicitly identified auxiliary service IDs instead:
/// unrelated BS channels may share a transport stream.
library;

import '../core/core.dart';
import 'epg_title_badges.dart';

/// BS multichannel IDs (secondary/tertiary services), not all BS services
/// sharing the same transport stream. In particular, WOWOW 191-193 and
/// BS10 200-202 are independent services and must remain visible.
/// 103 is the unnamed NHK BS auxiliary service (no events at all in
/// the measured capture, plan 116); under the per-transport-stream
/// rule used for terrestrial it is a subchannel of 101 like 102.
bool _isBsAuxiliaryServiceId(int id) =>
    (id >= 102 && id <= 104) ||
    (id >= 142 && id <= 149) ||
    (id >= 152 && id <= 159) ||
    (id >= 162 && id <= 169) ||
    (id >= 172 && id <= 179) ||
    (id >= 182 && id <= 189) ||
    id == 232 ||
    id == 233;

Set<int> bsSubchannelServiceIds(List<Channel> channels) => {
  for (final ch in channels)
    if (ch.broadcastingType == 3 &&
        ch.networkId == 4 &&
        ch.serviceType == 1 &&
        _isBsAuxiliaryServiceId(ch.serviceId))
      ch.serviceId,
};

/// Which broadcasting band a LiveTuner band container is, from
/// the last segment of its DIDL container id (the measured tree:
/// `0/video/LiveTuner/DTTB` / `.../BS` / `.../CS`, plan 39).
enum LiveBandKind { terrestrial, bs, cs, other }

LiveBandKind liveBandKind(LiveBand band) =>
    switch (band.containerId.split('/').last) {
      'DTTB' => LiveBandKind.terrestrial,
      'BS' => LiveBandKind.bs,
      'CS' => LiveBandKind.cs,
      _ => LiveBandKind.other,
    };

/// Hides only secondary channels when the user has disabled the setting.
/// Other bands (including CS) are left unchanged until verified separately.
EpgGuide guideWithSubchannelSetting(EpgGuide guide, bool showSubchannels) {
  if (showSubchannels) return guide;

  final channels = guide.services.map((s) => s.channel).toList();
  final hiddenIds = switch (guide.broadcastingType) {
    2 => subchannelServiceIds(channels),
    3 => bsSubchannelServiceIds(channels),
    _ => const <int>{},
  };
  if (hiddenIds.isEmpty) return guide;
  return EpgGuide(
    broadcastingType: guide.broadcastingType,
    services: guide.services
        .where((s) => !hiddenIds.contains(s.channel.serviceId))
        .toList(),
  );
}

/// The live channel list under the same subchannel switch as
/// the guide (Discord request, 2026-11-21): with the switch
/// off, terrestrial subchannels and BS auxiliary services drop
/// out of their bands. CS and unrecognised bands are left
/// unchanged, like the guide. Channels whose DIDL id carried
/// no (network, transport stream, service) identity cannot be
/// classified and stay visible.
List<LiveBand> liveBandsWithSubchannelSetting(
  List<LiveBand> bands,
  bool showSubchannels,
) {
  if (showSubchannels) return bands;
  return [
    for (final band in bands)
      LiveBand(
        containerId: band.containerId,
        title: band.title,
        channels: switch (liveBandKind(band)) {
          LiveBandKind.terrestrial => _terrestrialMainChannels(band.channels),
          LiveBandKind.bs => [
            for (final channel in band.channels)
              if (!_isBsAuxiliaryLiveChannel(channel)) channel,
          ],
          _ => band.channels,
        },
      ),
  ];
}

/// The terrestrial rule of [subchannelServiceIds] over live
/// channels: within a (networkId, transportStreamId) group the
/// lowest serviceId is the main channel, the rest are
/// subchannels.
List<LiveChannel> _terrestrialMainChannels(List<LiveChannel> channels) {
  final groups = <(int, int), List<LiveChannel>>{};
  for (final channel in channels) {
    final networkId = channel.networkId;
    final tsId = channel.transportStreamId;
    if (networkId == null || tsId == null || channel.serviceId == null) {
      continue;
    }
    groups.putIfAbsent((networkId, tsId), () => []).add(channel);
  }
  final hiddenIds = <String>{};
  for (final group in groups.values) {
    if (group.length < 2) continue;
    var mainServiceId = group.first.serviceId!;
    for (final channel in group) {
      if (channel.serviceId! < mainServiceId) {
        mainServiceId = channel.serviceId!;
      }
    }
    for (final channel in group) {
      if (channel.serviceId != mainServiceId) hiddenIds.add(channel.id);
    }
  }
  if (hiddenIds.isEmpty) return channels;
  return [
    for (final channel in channels)
      if (!hiddenIds.contains(channel.id)) channel,
  ];
}

/// The BS auxiliary-service rule over live channels. Live items
/// carry no serviceType, so the (networkId 4, auxiliary
/// serviceId) pair of [bsSubchannelServiceIds] is applied
/// as-is: the LiveTuner tree lists viewing services only.
bool _isBsAuxiliaryLiveChannel(LiveChannel channel) =>
    channel.networkId == 4 &&
    channel.serviceId != null &&
    _isBsAuxiliaryServiceId(channel.serviceId!);

int _bsStationGroupRoot(int serviceId) {
  if (serviceId >= 101 && serviceId <= 104) return 101;
  if (serviceId >= 141 && serviceId <= 149) return 141;
  if (serviceId >= 151 && serviceId <= 159) return 151;
  if (serviceId >= 161 && serviceId <= 169) return 161;
  if (serviceId >= 171 && serviceId <= 179) return 171;
  if (serviceId >= 181 && serviceId <= 189) return 181;
  if (serviceId >= 231 && serviceId <= 233) return 231;
  return serviceId;
}

/// Returns true when [a] and [b] belong to the same station's multi-channel
/// simulcast group (terrestrial same TS video services, or BS main+auxiliary
/// services excluding independent channels like WOWOW 191-193 / BS10 200-202).
bool areSameStationMultiChannels(Channel a, Channel b) {
  if (a.broadcastingType != b.broadcastingType) return false;
  if (a.serviceType != 1 || b.serviceType != 1) return false;
  if (a.networkId != b.networkId ||
      a.transportStreamId != b.transportStreamId) {
    return false;
  }
  if (a.broadcastingType == 2) return true;
  if (a.broadcastingType == 3 && a.networkId == 4) {
    final aAux = _isBsAuxiliaryServiceId(a.serviceId);
    final bAux = _isBsAuxiliaryServiceId(b.serviceId);
    if (!aAux && !bAux) return false;
    return _bsStationGroupRoot(a.serviceId) == _bsStationGroupRoot(b.serviceId);
  }
  return false;
}

/// Expands a virtualized `[startCol, endCol)` slice so multi-channel station
/// groups at the left/right edges stay intact for simulcast cell merging.
({int startCol, int endCol}) expandColRangeForMultiChannelGroups(
  List<EpgServiceGuide> services,
  int startCol,
  int endCol,
) {
  if (services.isEmpty || startCol >= endCol) {
    return (startCol: startCol, endCol: endCol);
  }
  var s = startCol.clamp(0, services.length);
  var e = endCol.clamp(0, services.length);
  while (s > 0 &&
      areSameStationMultiChannels(services[s - 1].channel, services[s].channel)) {
    s--;
  }
  while (e < services.length &&
      e > 0 &&
      areSameStationMultiChannels(services[e - 1].channel, services[e].channel)) {
    e++;
  }
  return (startCol: s, endCol: e);
}

/// Evaluates whether a main channel's [mainEvent] can merge across an adjacent
/// same-station subchannel's [subEvents] during `[mainEvent.start, mainEvent.end)`.
///
/// Returns `true` for standard ARIB simulcast cases:
/// - **Empty simulcast slot**: subchannel carries no overlapping events (or only
///   untitled filler events) during the slot.
/// - **Duplicate simulcast event**: subchannel carries exactly one overlapping
///   event whose cleaned title matches and start/end align within 2 minutes.
///
/// Returns `false` when the subchannel broadcasts a different programme or
/// multiple split programmes during the slot.
bool canMergeSimulcastSubchannelSlot({
  required EpgEvent mainEvent,
  required List<EpgEvent> subEvents,
  String? mainCleanTitle,
}) {
  final targetTitle =
      mainCleanTitle ??
      (mainEvent.title != null
          ? parseBroadcastTitleBadges(mainEvent.title!).cleanTitle
          : '');
  if (targetTitle.trim().isEmpty) return false;

  final overlapping = <EpgEvent>[];
  for (final ev in subEvents) {
    if (!ev.end.isAfter(mainEvent.start) || !ev.start.isBefore(mainEvent.end)) {
      continue;
    }
    overlapping.add(ev);
  }
  if (overlapping.isEmpty) return true;

  final titled = <EpgEvent>[
    for (final ev in overlapping)
      if ((ev.title ?? '').trim().isNotEmpty) ev,
  ];
  if (titled.isEmpty) return true;
  if (titled.length != 1) return false;

  final peer = titled.single;
  final startDiff = peer.start.difference(mainEvent.start).abs();
  final endDiff = peer.end.difference(mainEvent.end).abs();
  if (startDiff > const Duration(minutes: 2) ||
      endDiff > const Duration(minutes: 2)) {
    return false;
  }
  final peerClean = parseBroadcastTitleBadges(peer.title!).cleanTitle;
  return peerClean == targetTitle;
}
