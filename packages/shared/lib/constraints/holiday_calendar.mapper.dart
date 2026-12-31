// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
// ignore_for_file: type=lint
// ignore_for_file: invalid_use_of_protected_member
// ignore_for_file: unused_element, unnecessary_cast, override_on_non_overriding_member
// ignore_for_file: strict_raw_type, inference_failure_on_untyped_parameter

part of 'holiday_calendar.dart';

class HolidayEntryMapper extends ClassMapperBase<HolidayEntry> {
  HolidayEntryMapper._();

  static HolidayEntryMapper? _instance;
  static HolidayEntryMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = HolidayEntryMapper._());
    }
    return _instance!;
  }

  @override
  final String id = 'HolidayEntry';

  static String _$name(HolidayEntry v) => v.name;
  static const Field<HolidayEntry, String> _f$name = Field('name', _$name);
  static String _$start(HolidayEntry v) => v.start;
  static const Field<HolidayEntry, String> _f$start = Field('start', _$start);
  static String _$end(HolidayEntry v) => v.end;
  static const Field<HolidayEntry, String> _f$end = Field('end', _$end);
  static bool _$yearly(HolidayEntry v) => v.yearly;
  static const Field<HolidayEntry, bool> _f$yearly = Field(
    'yearly',
    _$yearly,
    opt: true,
    def: false,
  );

  @override
  final MappableFields<HolidayEntry> fields = const {
    #name: _f$name,
    #start: _f$start,
    #end: _f$end,
    #yearly: _f$yearly,
  };
  @override
  final bool ignoreNull = true;

  static HolidayEntry _instantiate(DecodingData data) {
    return HolidayEntry(
      name: data.dec(_f$name),
      start: data.dec(_f$start),
      end: data.dec(_f$end),
      yearly: data.dec(_f$yearly),
    );
  }

  @override
  final Function instantiate = _instantiate;

  static HolidayEntry fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<HolidayEntry>(map);
  }

  static HolidayEntry fromJson(String json) {
    return ensureInitialized().decodeJson<HolidayEntry>(json);
  }
}

mixin HolidayEntryMappable {
  String toJson() {
    return HolidayEntryMapper.ensureInitialized().encodeJson<HolidayEntry>(
      this as HolidayEntry,
    );
  }

  Map<String, dynamic> toMap() {
    return HolidayEntryMapper.ensureInitialized().encodeMap<HolidayEntry>(
      this as HolidayEntry,
    );
  }

  HolidayEntryCopyWith<HolidayEntry, HolidayEntry, HolidayEntry> get copyWith =>
      _HolidayEntryCopyWithImpl<HolidayEntry, HolidayEntry>(
        this as HolidayEntry,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return HolidayEntryMapper.ensureInitialized().stringifyValue(
      this as HolidayEntry,
    );
  }

  @override
  bool operator ==(Object other) {
    return HolidayEntryMapper.ensureInitialized().equalsValue(
      this as HolidayEntry,
      other,
    );
  }

  @override
  int get hashCode {
    return HolidayEntryMapper.ensureInitialized().hashValue(
      this as HolidayEntry,
    );
  }
}

extension HolidayEntryValueCopy<$R, $Out>
    on ObjectCopyWith<$R, HolidayEntry, $Out> {
  HolidayEntryCopyWith<$R, HolidayEntry, $Out> get $asHolidayEntry =>
      $base.as((v, t, t2) => _HolidayEntryCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class HolidayEntryCopyWith<$R, $In extends HolidayEntry, $Out>
    implements ClassCopyWith<$R, $In, $Out> {
  $R call({String? name, String? start, String? end, bool? yearly});
  HolidayEntryCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(Then<$Out2, $R2> t);
}

class _HolidayEntryCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, HolidayEntry, $Out>
    implements HolidayEntryCopyWith<$R, HolidayEntry, $Out> {
  _HolidayEntryCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<HolidayEntry> $mapper =
      HolidayEntryMapper.ensureInitialized();
  @override
  $R call({String? name, String? start, String? end, bool? yearly}) => $apply(
    FieldCopyWithData({
      if (name != null) #name: name,
      if (start != null) #start: start,
      if (end != null) #end: end,
      if (yearly != null) #yearly: yearly,
    }),
  );
  @override
  HolidayEntry $make(CopyWithData data) => HolidayEntry(
    name: data.get(#name, or: $value.name),
    start: data.get(#start, or: $value.start),
    end: data.get(#end, or: $value.end),
    yearly: data.get(#yearly, or: $value.yearly),
  );

  @override
  HolidayEntryCopyWith<$R2, HolidayEntry, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _HolidayEntryCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

class HolidayCalendarMapper extends SubClassMapperBase<HolidayCalendar> {
  HolidayCalendarMapper._();

  static HolidayCalendarMapper? _instance;
  static HolidayCalendarMapper ensureInitialized() {
    if (_instance == null) {
      MapperContainer.globals.use(_instance = HolidayCalendarMapper._());
      CouchDocumentBaseMapper.ensureInitialized().addSubMapper(_instance!);
      HolidayEntryMapper.ensureInitialized();
      AttachmentInfoMapper.ensureInitialized();
      RevisionsMapper.ensureInitialized();
      RevsInfoMapper.ensureInitialized();
    }
    return _instance!;
  }

  @override
  final String id = 'HolidayCalendar';

  static List<HolidayEntry> _$entries(HolidayCalendar v) => v.entries;
  static const Field<HolidayCalendar, List<HolidayEntry>> _f$entries = Field(
    'entries',
    _$entries,
    opt: true,
    def: const [],
  );
  static String? _$id(HolidayCalendar v) => v.id;
  static const Field<HolidayCalendar, String> _f$id = Field(
    'id',
    _$id,
    key: r'_id',
    opt: true,
  );
  static String? _$rev(HolidayCalendar v) => v.rev;
  static const Field<HolidayCalendar, String> _f$rev = Field(
    'rev',
    _$rev,
    key: r'_rev',
    opt: true,
  );
  static Map<String, AttachmentInfo>? _$attachments(HolidayCalendar v) =>
      v.attachments;
  static const Field<HolidayCalendar, Map<String, AttachmentInfo>>
  _f$attachments = Field(
    'attachments',
    _$attachments,
    key: r'_attachments',
    opt: true,
  );
  static bool _$deleted(HolidayCalendar v) => v.deleted;
  static const Field<HolidayCalendar, bool> _f$deleted = Field(
    'deleted',
    _$deleted,
    key: r'_deleted',
    opt: true,
    def: false,
  );
  static Revisions? _$revisions(HolidayCalendar v) => v.revisions;
  static const Field<HolidayCalendar, Revisions> _f$revisions = Field(
    'revisions',
    _$revisions,
    key: r'_revisions',
    opt: true,
  );
  static List<RevsInfo>? _$revsInfo(HolidayCalendar v) => v.revsInfo;
  static const Field<HolidayCalendar, List<RevsInfo>> _f$revsInfo = Field(
    'revsInfo',
    _$revsInfo,
    key: r'_revs_info',
    opt: true,
  );
  static Map<String, dynamic> _$unmappedProps(HolidayCalendar v) =>
      v.unmappedProps;
  static const Field<HolidayCalendar, Map<String, dynamic>> _f$unmappedProps =
      Field('unmappedProps', _$unmappedProps, opt: true, def: const {});

  @override
  final MappableFields<HolidayCalendar> fields = const {
    #entries: _f$entries,
    #id: _f$id,
    #rev: _f$rev,
    #attachments: _f$attachments,
    #deleted: _f$deleted,
    #revisions: _f$revisions,
    #revsInfo: _f$revsInfo,
    #unmappedProps: _f$unmappedProps,
  };
  @override
  final bool ignoreNull = true;

  @override
  final String discriminatorKey = '!doc_type';
  @override
  final dynamic discriminatorValue = 'holiday_calendar';
  @override
  late final ClassMapperBase superMapper =
      CouchDocumentBaseMapper.ensureInitialized();

  @override
  final MappingHook superHook = const ChainedHook([
    CouchDocumentBaseRawHook(),
    UnmappedPropertiesHook('unmappedProps'),
  ]);

  static HolidayCalendar _instantiate(DecodingData data) {
    return HolidayCalendar(
      entries: data.dec(_f$entries),
      id: data.dec(_f$id),
      rev: data.dec(_f$rev),
      attachments: data.dec(_f$attachments),
      deleted: data.dec(_f$deleted),
      revisions: data.dec(_f$revisions),
      revsInfo: data.dec(_f$revsInfo),
      unmappedProps: data.dec(_f$unmappedProps),
    );
  }

  @override
  final Function instantiate = _instantiate;

  static HolidayCalendar fromMap(Map<String, dynamic> map) {
    return ensureInitialized().decodeMap<HolidayCalendar>(map);
  }

  static HolidayCalendar fromJson(String json) {
    return ensureInitialized().decodeJson<HolidayCalendar>(json);
  }
}

mixin HolidayCalendarMappable {
  String toJson() {
    return HolidayCalendarMapper.ensureInitialized()
        .encodeJson<HolidayCalendar>(this as HolidayCalendar);
  }

  Map<String, dynamic> toMap() {
    return HolidayCalendarMapper.ensureInitialized().encodeMap<HolidayCalendar>(
      this as HolidayCalendar,
    );
  }

  HolidayCalendarCopyWith<HolidayCalendar, HolidayCalendar, HolidayCalendar>
  get copyWith =>
      _HolidayCalendarCopyWithImpl<HolidayCalendar, HolidayCalendar>(
        this as HolidayCalendar,
        $identity,
        $identity,
      );
  @override
  String toString() {
    return HolidayCalendarMapper.ensureInitialized().stringifyValue(
      this as HolidayCalendar,
    );
  }

  @override
  bool operator ==(Object other) {
    return HolidayCalendarMapper.ensureInitialized().equalsValue(
      this as HolidayCalendar,
      other,
    );
  }

  @override
  int get hashCode {
    return HolidayCalendarMapper.ensureInitialized().hashValue(
      this as HolidayCalendar,
    );
  }
}

extension HolidayCalendarValueCopy<$R, $Out>
    on ObjectCopyWith<$R, HolidayCalendar, $Out> {
  HolidayCalendarCopyWith<$R, HolidayCalendar, $Out> get $asHolidayCalendar =>
      $base.as((v, t, t2) => _HolidayCalendarCopyWithImpl<$R, $Out>(v, t, t2));
}

abstract class HolidayCalendarCopyWith<$R, $In extends HolidayCalendar, $Out>
    implements CouchDocumentBaseCopyWith<$R, $In, $Out> {
  ListCopyWith<
    $R,
    HolidayEntry,
    HolidayEntryCopyWith<$R, HolidayEntry, HolidayEntry>
  >
  get entries;
  @override
  MapCopyWith<
    $R,
    String,
    AttachmentInfo,
    AttachmentInfoCopyWith<$R, AttachmentInfo, AttachmentInfo>
  >?
  get attachments;
  @override
  RevisionsCopyWith<$R, Revisions, Revisions>? get revisions;
  @override
  ListCopyWith<$R, RevsInfo, RevsInfoCopyWith<$R, RevsInfo, RevsInfo>>?
  get revsInfo;
  @override
  MapCopyWith<$R, String, dynamic, ObjectCopyWith<$R, dynamic, dynamic>?>
  get unmappedProps;
  @override
  $R call({
    List<HolidayEntry>? entries,
    String? id,
    String? rev,
    Map<String, AttachmentInfo>? attachments,
    bool? deleted,
    Revisions? revisions,
    List<RevsInfo>? revsInfo,
    Map<String, dynamic>? unmappedProps,
  });
  HolidayCalendarCopyWith<$R2, $In, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  );
}

class _HolidayCalendarCopyWithImpl<$R, $Out>
    extends ClassCopyWithBase<$R, HolidayCalendar, $Out>
    implements HolidayCalendarCopyWith<$R, HolidayCalendar, $Out> {
  _HolidayCalendarCopyWithImpl(super.value, super.then, super.then2);

  @override
  late final ClassMapperBase<HolidayCalendar> $mapper =
      HolidayCalendarMapper.ensureInitialized();
  @override
  ListCopyWith<
    $R,
    HolidayEntry,
    HolidayEntryCopyWith<$R, HolidayEntry, HolidayEntry>
  >
  get entries => ListCopyWith(
    $value.entries,
    (v, t) => v.copyWith.$chain(t),
    (v) => call(entries: v),
  );
  @override
  MapCopyWith<
    $R,
    String,
    AttachmentInfo,
    AttachmentInfoCopyWith<$R, AttachmentInfo, AttachmentInfo>
  >?
  get attachments => $value.attachments != null
      ? MapCopyWith(
          $value.attachments!,
          (v, t) => v.copyWith.$chain(t),
          (v) => call(attachments: v),
        )
      : null;
  @override
  RevisionsCopyWith<$R, Revisions, Revisions>? get revisions =>
      $value.revisions?.copyWith.$chain((v) => call(revisions: v));
  @override
  ListCopyWith<$R, RevsInfo, RevsInfoCopyWith<$R, RevsInfo, RevsInfo>>?
  get revsInfo => $value.revsInfo != null
      ? ListCopyWith(
          $value.revsInfo!,
          (v, t) => v.copyWith.$chain(t),
          (v) => call(revsInfo: v),
        )
      : null;
  @override
  MapCopyWith<$R, String, dynamic, ObjectCopyWith<$R, dynamic, dynamic>?>
  get unmappedProps => MapCopyWith(
    $value.unmappedProps,
    (v, t) => ObjectCopyWith(v, $identity, t),
    (v) => call(unmappedProps: v),
  );
  @override
  $R call({
    List<HolidayEntry>? entries,
    Object? id = $none,
    Object? rev = $none,
    Object? attachments = $none,
    bool? deleted,
    Object? revisions = $none,
    Object? revsInfo = $none,
    Map<String, dynamic>? unmappedProps,
  }) => $apply(
    FieldCopyWithData({
      if (entries != null) #entries: entries,
      if (id != $none) #id: id,
      if (rev != $none) #rev: rev,
      if (attachments != $none) #attachments: attachments,
      if (deleted != null) #deleted: deleted,
      if (revisions != $none) #revisions: revisions,
      if (revsInfo != $none) #revsInfo: revsInfo,
      if (unmappedProps != null) #unmappedProps: unmappedProps,
    }),
  );
  @override
  HolidayCalendar $make(CopyWithData data) => HolidayCalendar(
    entries: data.get(#entries, or: $value.entries),
    id: data.get(#id, or: $value.id),
    rev: data.get(#rev, or: $value.rev),
    attachments: data.get(#attachments, or: $value.attachments),
    deleted: data.get(#deleted, or: $value.deleted),
    revisions: data.get(#revisions, or: $value.revisions),
    revsInfo: data.get(#revsInfo, or: $value.revsInfo),
    unmappedProps: data.get(#unmappedProps, or: $value.unmappedProps),
  );

  @override
  HolidayCalendarCopyWith<$R2, HolidayCalendar, $Out2> $chain<$R2, $Out2>(
    Then<$Out2, $R2> t,
  ) => _HolidayCalendarCopyWithImpl<$R2, $Out2>($value, $cast, t);
}

