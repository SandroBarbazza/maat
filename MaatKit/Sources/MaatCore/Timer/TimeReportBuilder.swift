import Foundation

/// Auswertung gebuchter Segmente (rein).
///
/// Jedes Segment zählt einmal: für seine Aufgabe oder, im Block ohne Aufgabe, für den Block. Bereiche
/// kommen von dieser Identität. Der Bereichsfilter beschränkt `perTask`, `perArea` und
/// `combinedSeconds`; `perBlock` zeigt die Blocksitzungen im Zeitraum vollständig. Segmente werden auf
/// `interval` beschnitten. Jede Summe wird einmal auf ganze Sekunden abgerundet; Nullsummen entfallen.
enum TimeReportBuilder {
    static func build(
        segments: [WorkSegment],
        blockBySession: [MaatID: MaatID],
        areasByItem: [MaatID: Set<MaatID>],
        query: TimeQuery
    ) -> TimeReport {
        var perTask: [MaatID: TimeInterval] = [:]
        var blockTotal: [MaatID: TimeInterval] = [:]
        var blockUnassigned: [MaatID: TimeInterval] = [:]
        var perArea: [MaatID: TimeInterval] = [:]
        var combined: TimeInterval = 0

        for segment in segments {
            guard let duration = clippedDuration(segment, to: query.interval) else { continue }
            let block = blockBySession[segment.sessionID]
            if let block {
                blockTotal[block, default: 0] += duration
                if segment.taskItemID == nil {
                    blockUnassigned[block, default: 0] += duration
                }
            }

            let identity = segment.taskItemID ?? block
            let areas = identity.flatMap { areasByItem[$0] } ?? []
            let counted: Set<MaatID>
            if let selected = query.areaIDs {
                counted = areas.intersection(selected)
                guard !counted.isEmpty else { continue }
            } else {
                counted = areas
            }
            if let task = segment.taskItemID {
                perTask[task, default: 0] += duration
            }
            for area in counted {
                perArea[area, default: 0] += duration
            }
            combined += duration
        }

        var perBlock: [MaatID: BlockTime] = [:]
        for (block, total) in blockTotal {
            let totalSeconds = TimeLedger.wholeSeconds(total)
            guard totalSeconds > 0 else { continue }
            perBlock[block] = BlockTime(
                totalSeconds: totalSeconds,
                unassignedSeconds: TimeLedger.wholeSeconds(blockUnassigned[block] ?? 0)
            )
        }

        return TimeReport(
            perTask: TimeLedger.wholeSecondsByKey(perTask),
            perBlock: perBlock,
            perArea: TimeLedger.wholeSecondsByKey(perArea),
            combinedSeconds: TimeLedger.wholeSeconds(combined)
        )
    }

    /// Identitäten, deren Bereiche die Auswertung braucht.
    static func identities(of segments: [WorkSegment], blockBySession: [MaatID: MaatID]) -> Set<MaatID> {
        var result = Set<MaatID>()
        for segment in segments {
            if let identity = segment.taskItemID ?? blockBySession[segment.sessionID] {
                result.insert(identity)
            }
        }
        return result
    }

    /// Bereichszugehörigkeit je Datensatz aus aktiver Planung und Verlauf.
    static func areaMembership(_ snapshot: PlanningSnapshot) -> [MaatID: Set<MaatID>] {
        var result: [MaatID: Set<MaatID>] = [:]
        for item in snapshot.items + snapshot.history {
            guard let id = recordID(of: item) else { continue }
            result[id, default: []].formUnion(item.areaIDs)
        }
        return result
    }

    static func recordID(of item: PlanItem) -> MaatID? {
        if let id = item.record?.id {
            return id
        }
        if case .record(let id) = item.id {
            return id
        }
        return nil
    }

    private static func clippedDuration(_ segment: WorkSegment, to interval: DateInterval?) -> TimeInterval? {
        var start = segment.start
        var end = segment.end
        if let interval {
            start = max(start, interval.start)
            end = min(end, interval.end)
        }
        guard end > start else { return nil }
        return end.timeIntervalSince(start)
    }
}
