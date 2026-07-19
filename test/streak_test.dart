import 'package:analytics_toolkit/analytics_toolkit.dart';
import 'package:test/test.dart';

/// Streak measure execution.
///
/// The result is a `TableResult` with one row per entity and exactly
/// four columns: `entityId` (group-key, string), `entityLabel`
/// (measure, string), `currentStreak` (measure, integer), and
/// `longestStreak` (measure, integer). Rows are sorted by current
/// streak desc, then longest streak desc, then entity label asc.
/// `topN` truncates the result; the dropped count is reported as
/// `truncatedCount`. `asOf` is required. Query filters select the
/// records the streak computes over, before per-entity grouping —
/// an entity with no surviving records produces no row.
void main() {
  /// Builds a habits source. The status field is an enumeration and
  /// the entityLabelField is a separate string field.
  SourceDef habitsSource() => SourceDef(
    sourceId: 'habits',
    displayName: 'Habits',
    fields: const [
      FieldDef(
        sourceId: 'habits',
        fieldId: 'habitId',
        displayName: 'Habit ID',
        fieldType: FieldType.string,
        filterable: true,
        groupable: true,
        aggregatable: false,
        sortable: true,
      ),
      FieldDef(
        sourceId: 'habits',
        fieldId: 'scheduledAt',
        displayName: 'Scheduled At',
        fieldType: FieldType.dateTime,
        filterable: true,
        groupable: true,
        aggregatable: false,
        sortable: true,
      ),
      FieldDef(
        sourceId: 'habits',
        fieldId: 'status',
        displayName: 'Status',
        fieldType: FieldType.enumeration,
        filterable: true,
        groupable: true,
        aggregatable: false,
        sortable: true,
      ),
      FieldDef(
        sourceId: 'habits',
        fieldId: 'label',
        displayName: 'Label',
        fieldType: FieldType.string,
        filterable: true,
        groupable: true,
        aggregatable: false,
        sortable: true,
      ),
      FieldDef(
        sourceId: 'habits',
        fieldId: 'active',
        displayName: 'Active',
        fieldType: FieldType.boolean,
        filterable: true,
        groupable: true,
        aggregatable: false,
        sortable: true,
      ),
    ],
  );

  FieldRef refOf(String id) => FieldRef(sourceId: 'habits', fieldId: id);

  /// Builds a streak measure with the standard field set; optional
  /// [entityLabelField] and [topN].
  StreakMeasure streak({FieldRef? entityLabelField, int? topN}) =>
      StreakMeasure(
        entityIdField: refOf('habitId'),
        scheduledDateField: refOf('scheduledAt'),
        statusField: refOf('status'),
        completedStatusValue: 'done',
        entityLabelField: entityLabelField,
        topN: topN,
      );

  /// Builds a single record for habit [id] on [day] with [status].
  SourceRecord record({
    required String id,
    required int day,
    required String status,
    String? label,
    bool? active,
  }) => SourceRecord(
    fields: {
      'habitId': StringValue(id),
      'scheduledAt': DateTimeValue(DateTime(2026, 5, day)),
      'status': EnumValue(status),
      if (label != null) 'label': StringValue(label),
      if (active != null) 'active': BoolValue(active),
    },
  );

  Result<AnalyticsResult, AnalyticsError> run(
    StreakMeasure measure,
    List<SourceRecord> records, {
    List<Filter> filters = const [],
    DateTime? asOf,
  }) => AnalyticsExecutor.execute(
    query: AnalyticsQuerySpec(
      source: 'habits',
      measures: [measure],
      filters: filters,
    ),
    records: records,
    sources: [habitsSource()],
    asOf: asOf,
  );

  /// `active == true` — the filter group's standard entity selector.
  Filter activeIsTrue() => Filter(
    fieldRef: refOf('active'),
    operator: FilterOperator.equals,
    value: const BoolValue(true),
  );

  // ────────────────────────────────────────────────────────────────────
  // 4-column shape
  // ────────────────────────────────────────────────────────────────────

  group('streak result shape — 4 columns, 1 row per entity', () {
    test('TableResult has exactly four columns in the documented order', () {
      final result = run(streak(), [
        record(id: 'h1', day: 1, status: 'done'),
      ], asOf: DateTime(2026, 5, 1));
      final table = result.okOrNull as TableResult;
      expect(table.columns, hasLength(4));
      expect(table.columns[0].label, 'entityId');
      expect(table.columns[1].label, 'entityLabel');
      expect(table.columns[2].label, 'currentStreak');
      expect(table.columns[3].label, 'longestStreak');
    });

    test('column kinds: entityId is groupKey, the other three are measure', () {
      final table =
          run(streak(), [
                record(id: 'h1', day: 1, status: 'done'),
              ], asOf: DateTime(2026, 5, 1)).okOrNull
              as TableResult;
      expect(table.columns[0].kind, TableColumnKind.groupKey);
      for (final c in table.columns.sublist(1)) {
        expect(c.kind, TableColumnKind.measure);
      }
    });

    test('column field types: string, string, integer, integer', () {
      final table =
          run(streak(), [
                record(id: 'h1', day: 1, status: 'done'),
              ], asOf: DateTime(2026, 5, 1)).okOrNull
              as TableResult;
      expect(table.columns[0].fieldType, FieldType.string);
      expect(table.columns[1].fieldType, FieldType.string);
      expect(table.columns[2].fieldType, FieldType.integer);
      expect(table.columns[3].fieldType, FieldType.integer);
    });

    test('row key is length 1 wrapping a StringBucketKey of the entity id', () {
      final table =
          run(streak(), [
                record(id: 'h1', day: 1, status: 'done'),
              ], asOf: DateTime(2026, 5, 1)).okOrNull
              as TableResult;
      expect(table.rowKeys, hasLength(1));
      expect(table.rowKeys.single.keys, [const StringBucketKey('h1')]);
    });

    test('one row per distinct entity id', () {
      final table =
          run(streak(), [
                record(id: 'h1', day: 1, status: 'done'),
                record(id: 'h2', day: 1, status: 'done'),
                record(id: 'h1', day: 2, status: 'done'),
              ], asOf: DateTime(2026, 5, 2)).okOrNull
              as TableResult;
      expect(table.rowCount, 2);
    });
  });

  // ────────────────────────────────────────────────────────────────────
  // Current / longest streak math
  // ────────────────────────────────────────────────────────────────────

  group('current and longest streak math', () {
    test('docstring example — days 1-5 done, 6-7 missed, 8-10 done', () {
      // asOf=day 10 → current=3 (days 8-10), longest=5 (days 1-5).
      final records = <SourceRecord>[
        for (final d in [1, 2, 3, 4, 5])
          record(id: 'h1', day: d, status: 'done'),
        record(id: 'h1', day: 6, status: 'missed'),
        record(id: 'h1', day: 7, status: 'missed'),
        for (final d in [8, 9, 10]) record(id: 'h1', day: d, status: 'done'),
      ];
      final table =
          run(streak(), records, asOf: DateTime(2026, 5, 10)).okOrNull
              as TableResult;
      expect(table.columns[2].values.single, const IntValue(3));
      expect(table.columns[3].values.single, const IntValue(5));
    });

    test('today scheduled but not yet completed: current streak preserved', () {
      // Days 1, 2: done. Day 3 (today/asOf): scheduled but not done.
      // The streak should remain 2, not break to 0.
      final records = [
        record(id: 'h1', day: 1, status: 'done'),
        record(id: 'h1', day: 2, status: 'done'),
        record(id: 'h1', day: 3, status: 'missed'),
      ];
      final table =
          run(streak(), records, asOf: DateTime(2026, 5, 3)).okOrNull
              as TableResult;
      expect(table.columns[2].values.single, const IntValue(2));
    });

    test('past scheduled day without completion breaks the streak', () {
      // Day 1: done. Day 2: missed (in the past, before asOf=day 3).
      // The streak breaks.
      final records = [
        record(id: 'h1', day: 1, status: 'done'),
        record(id: 'h1', day: 2, status: 'missed'),
      ];
      final table =
          run(streak(), records, asOf: DateTime(2026, 5, 3)).okOrNull
              as TableResult;
      expect(table.columns[2].values.single, const IntValue(0));
      expect(table.columns[3].values.single, const IntValue(1));
    });
  });

  // ────────────────────────────────────────────────────────────────────
  // Label resolution
  // ────────────────────────────────────────────────────────────────────

  group('entityLabel resolution', () {
    test('entityLabelField set → first non-empty label per entity', () {
      final records = [
        record(id: 'h1', day: 1, status: 'done', label: 'Morning run'),
      ];
      final table =
          run(
                streak(entityLabelField: refOf('label')),
                records,
                asOf: DateTime(2026, 5, 1),
              ).okOrNull
              as TableResult;
      expect(
        table.columnByLabel('entityLabel')!.values.single,
        const StringValue('Morning run'),
      );
    });

    test('entityLabelField null → falls back to entity id', () {
      final records = [record(id: 'h1', day: 1, status: 'done')];
      final table =
          run(streak(), records, asOf: DateTime(2026, 5, 1)).okOrNull
              as TableResult;
      expect(
        table.columnByLabel('entityLabel')!.values.single,
        const StringValue('h1'),
      );
    });
  });

  // ────────────────────────────────────────────────────────────────────
  // topN truncation
  // ────────────────────────────────────────────────────────────────────

  group('topN truncation', () {
    test('keeps topN rows by current streak descending', () {
      // Three entities: h1 has current 3, h2 has current 1, h3 has
      // current 2. topN=2 keeps h1 then h3.
      final records = <SourceRecord>[
        for (final d in [1, 2, 3]) record(id: 'h1', day: d, status: 'done'),
        record(id: 'h2', day: 1, status: 'done'),
        for (final d in [1, 2]) record(id: 'h3', day: d, status: 'done'),
      ];
      final table =
          run(streak(topN: 2), records, asOf: DateTime(2026, 5, 3)).okOrNull
              as TableResult;
      expect(table.rowCount, 2);
      // First row: h1 with current=3. Second: h3 with current=2.
      expect(
        table.columnByLabel('entityId')!.values[0],
        const StringValue('h1'),
      );
      expect(
        table.columnByLabel('entityId')!.values[1],
        const StringValue('h3'),
      );
      expect(table.truncatedCount, 1);
    });

    test('no topN → truncatedCount is 0', () {
      final records = [
        record(id: 'h1', day: 1, status: 'done'),
        record(id: 'h2', day: 1, status: 'done'),
      ];
      final table =
          run(streak(), records, asOf: DateTime(2026, 5, 1)).okOrNull
              as TableResult;
      expect(table.truncatedCount, 0);
    });

    test('topN >= total rows → no truncation', () {
      final records = [
        record(id: 'h1', day: 1, status: 'done'),
        record(id: 'h2', day: 1, status: 'done'),
      ];
      final table =
          run(streak(topN: 10), records, asOf: DateTime(2026, 5, 1)).okOrNull
              as TableResult;
      expect(table.rowCount, 2);
      expect(table.truncatedCount, 0);
    });
  });

  // ────────────────────────────────────────────────────────────────────
  // asOf is required
  // ────────────────────────────────────────────────────────────────────

  group('asOf is required', () {
    test('streak query without asOf returns preconditionViolation', () {
      final result = run(
        streak(),
        [record(id: 'h1', day: 1, status: 'done')],
        // asOf intentionally omitted
      );
      expect(result.isErr, isTrue);
      expect(result.errOrNull!.kind, AnalyticsErrorKind.preconditionViolation);
    });
  });

  // ────────────────────────────────────────────────────────────────────
  // Filters select the input record set
  // ────────────────────────────────────────────────────────────────────

  group('filters select the input record set', () {
    test('entity whose records all fail the filters produces no row', () {
      // h1 and h2 share an identical done history (days 1-3). All of
      // h1's records carry active=true, all of h2's active=false.
      // Unfiltered, both entities appear. Filtering active == true
      // keeps h1's row — with the same streak values the unfiltered
      // run gives it — and h2 vanishes entirely rather than appearing
      // with a zero streak.
      final records = <SourceRecord>[
        for (final d in [1, 2, 3]) ...[
          record(id: 'h1', day: d, status: 'done', active: true),
          record(id: 'h2', day: d, status: 'done', active: false),
        ],
      ];
      final asOf = DateTime(2026, 5, 3);

      final unfiltered =
          run(streak(), records, asOf: asOf).okOrNull as TableResult;
      expect(unfiltered.rowCount, 2);

      final table =
          run(streak(), records, filters: [activeIsTrue()], asOf: asOf).okOrNull
              as TableResult;
      expect(table.rowCount, 1);
      expect(
        table.columnByLabel('entityId')!.values.single,
        const StringValue('h1'),
      );
      expect(
        table.columnByLabel('currentStreak')!.values.single,
        const IntValue(3),
      );
      expect(
        table.columnByLabel('longestStreak')!.values.single,
        const IntValue(3),
      );
    });

    test('record-level narrowing rebuilds the scheduled/completed sets', () {
      // One entity: days 1-2 done, day 3 skipped, days 4-5 done.
      // Unfiltered, the uncompleted day 3 breaks the run: current 2,
      // longest 2. Filtering status != 'skipped' drops day 3 from the
      // scheduled set entirely, so the two runs join: current 4,
      // longest 4. Also pins that notEquals reaches the streak
      // pipeline.
      final records = [
        record(id: 'h1', day: 1, status: 'done'),
        record(id: 'h1', day: 2, status: 'done'),
        record(id: 'h1', day: 3, status: 'skipped'),
        record(id: 'h1', day: 4, status: 'done'),
        record(id: 'h1', day: 5, status: 'done'),
      ];
      final asOf = DateTime(2026, 5, 5);

      final unfiltered =
          run(streak(), records, asOf: asOf).okOrNull as TableResult;
      expect(
        unfiltered.columnByLabel('currentStreak')!.values.single,
        const IntValue(2),
      );
      expect(
        unfiltered.columnByLabel('longestStreak')!.values.single,
        const IntValue(2),
      );

      final table =
          run(
                streak(),
                records,
                filters: [
                  Filter(
                    fieldRef: refOf('status'),
                    operator: FilterOperator.notEquals,
                    value: const EnumValue('skipped'),
                  ),
                ],
                asOf: asOf,
              ).okOrNull
              as TableResult;
      expect(
        table.columnByLabel('currentStreak')!.values.single,
        const IntValue(4),
      );
      expect(
        table.columnByLabel('longestStreak')!.values.single,
        const IntValue(4),
      );
    });

    test('filters that remove every record yield an empty table', () {
      // No entity survives → zero rows and truncatedCount 0, not an
      // error. The 4-column shape is preserved even when empty.
      final records = [
        record(id: 'h1', day: 1, status: 'done', active: false),
        record(id: 'h2', day: 1, status: 'done', active: false),
      ];
      final result = run(
        streak(),
        records,
        filters: [activeIsTrue()],
        asOf: DateTime(2026, 5, 1),
      );
      expect(result.isOk, isTrue);
      final table = result.okOrNull as TableResult;
      expect(table.rowCount, 0);
      expect(table.truncatedCount, 0);
      expect(table.columns, hasLength(4));
    });

    test('inList keeps only the listed entities', () {
      final records = [
        record(id: 'h1', day: 1, status: 'done'),
        record(id: 'h2', day: 1, status: 'done'),
        record(id: 'h3', day: 1, status: 'done'),
      ];
      final table =
          run(
                streak(),
                records,
                filters: [
                  Filter(
                    fieldRef: refOf('habitId'),
                    operator: FilterOperator.inList,
                    value: StringListValue(const ['h1', 'h3']),
                  ),
                ],
                asOf: DateTime(2026, 5, 1),
              ).okOrNull
              as TableResult;
      // h1 and h3 tie on both streaks → entity label ascending.
      expect(table.columnByLabel('entityId')!.values, [
        const StringValue('h1'),
        const StringValue('h3'),
      ]);
    });

    test(
      'a record missing the filtered field fails equals against non-null',
      () {
        // h1's records carry the `active` field; h2's omit it. The
        // absent field is treated as null, which never equals a
        // non-null filter value — so h2 is excluded.
        final records = [
          record(id: 'h1', day: 1, status: 'done', active: true),
          record(id: 'h2', day: 1, status: 'done'),
        ];
        final table =
            run(
                  streak(),
                  records,
                  filters: [activeIsTrue()],
                  asOf: DateTime(2026, 5, 1),
                ).okOrNull
                as TableResult;
        expect(table.rowCount, 1);
        expect(
          table.columnByLabel('entityId')!.values.single,
          const StringValue('h1'),
        );
      },
    );

    test('asOf precondition fires even when filters remove every record', () {
      // The asOf requirement is a caller-contract check, independent
      // of data — it fires even when the filters would leave no
      // records to compute over.
      final result = run(
        streak(),
        [record(id: 'h1', day: 1, status: 'done', active: false)],
        filters: [activeIsTrue()],
        // asOf intentionally omitted
      );
      expect(result.isErr, isTrue);
      expect(result.errOrNull!.kind, AnalyticsErrorKind.preconditionViolation);
    });
  });
}
