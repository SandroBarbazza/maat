import Foundation

// Alle maat-Datensätze. Felder öffentlich und veränderlich, memberweiser öffentlicher
// Initialisierer in Feldreihenfolge. Kein Geheimnis steht je in einem Datensatz.

public struct Area: MaatRecord {
    public static var kind: RecordKind { .area }

    public var id: MaatID
    public var name: String
    public var colorName: String?
    public var targetListID: String?
    public var targetCalendarID: String?
    public var sortIndex: Int
    public var archivedAt: Date?

    public init(
        id: MaatID,
        name: String,
        colorName: String? = nil,
        targetListID: String? = nil,
        targetCalendarID: String? = nil,
        sortIndex: Int,
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.colorName = colorName
        self.targetListID = targetListID
        self.targetCalendarID = targetCalendarID
        self.sortIndex = sortIndex
        self.archivedAt = archivedAt
    }
}

public struct AreaSource: MaatRecord {
    public static var kind: RecordKind { .areaSource }

    public var id: MaatID
    public var areaID: MaatID
    public var calendarID: String
    public var entity: AppleEntity

    public init(id: MaatID, areaID: MaatID, calendarID: String, entity: AppleEntity) {
        self.id = id
        self.areaID = areaID
        self.calendarID = calendarID
        self.entity = entity
    }
}

public struct ItemRecord: MaatRecord {
    public static var kind: RecordKind { .item }

    public var id: MaatID
    public var ref: AppleItemKey
    public var state: LinkState
    public var lastKnown: ItemFingerprint
    public var isWorkBlock: Bool
    public var isDeadline: Bool
    public var parentID: MaatID?
    public var seriesID: MaatID?
    public var startedAt: Date?
    public var createdAt: Date

    public init(
        id: MaatID,
        ref: AppleItemKey,
        state: LinkState,
        lastKnown: ItemFingerprint,
        isWorkBlock: Bool,
        isDeadline: Bool,
        parentID: MaatID? = nil,
        seriesID: MaatID? = nil,
        startedAt: Date? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.ref = ref
        self.state = state
        self.lastKnown = lastKnown
        self.isWorkBlock = isWorkBlock
        self.isDeadline = isDeadline
        self.parentID = parentID
        self.seriesID = seriesID
        self.startedAt = startedAt
        self.createdAt = createdAt
    }
}

public struct AreaAssignment: MaatRecord {
    public static var kind: RecordKind { .areaAssignment }

    public var id: MaatID
    public var areaID: MaatID
    public var itemID: MaatID

    public init(id: MaatID, areaID: MaatID, itemID: MaatID) {
        self.id = id
        self.areaID = areaID
        self.itemID = itemID
    }
}

public struct BlockTask: MaatRecord {
    public static var kind: RecordKind { .blockTask }

    public var id: MaatID
    public var blockItemID: MaatID
    public var taskItemID: MaatID
    public var sortIndex: Int

    public init(id: MaatID, blockItemID: MaatID, taskItemID: MaatID, sortIndex: Int) {
        self.id = id
        self.blockItemID = blockItemID
        self.taskItemID = taskItemID
        self.sortIndex = sortIndex
    }
}

public struct DeadlineLink: MaatRecord {
    public static var kind: RecordKind { .deadlineLink }

    public var id: MaatID
    public var deadlineItemID: MaatID
    public var taskItemID: MaatID

    public init(id: MaatID, deadlineItemID: MaatID, taskItemID: MaatID) {
        self.id = id
        self.deadlineItemID = deadlineItemID
        self.taskItemID = taskItemID
    }
}

public struct Dependency: MaatRecord {
    public static var kind: RecordKind { .dependency }

    public var id: MaatID
    public var blockedItemID: MaatID
    public var prerequisiteItemID: MaatID

    public init(id: MaatID, blockedItemID: MaatID, prerequisiteItemID: MaatID) {
        self.id = id
        self.blockedItemID = blockedItemID
        self.prerequisiteItemID = prerequisiteItemID
    }
}

public struct Earmark: MaatRecord {
    public static var kind: RecordKind { .earmark }

    public var id: MaatID
    public var itemID: MaatID
    public var day: DayKey

    public init(id: MaatID, itemID: MaatID, day: DayKey) {
        self.id = id
        self.itemID = itemID
        self.day = day
    }
}

public struct Estimate: MaatRecord {
    public static var kind: RecordKind { .estimate }

    public var id: MaatID
    public var itemID: MaatID
    public var totalMinutes: Int

    public init(id: MaatID, itemID: MaatID, totalMinutes: Int) {
        self.id = id
        self.itemID = itemID
        self.totalMinutes = totalMinutes
    }
}

public struct RecurringSeries: MaatRecord {
    public static var kind: RecordKind { .series }

    public var id: MaatID
    public var recurrence: TaskRecurrence
    public var currentItemID: MaatID?
    public var currentDue: DueDate?
    public var pendingFollowUp: PendingFollowUp?

    public init(
        id: MaatID,
        recurrence: TaskRecurrence,
        currentItemID: MaatID? = nil,
        currentDue: DueDate? = nil,
        pendingFollowUp: PendingFollowUp? = nil
    ) {
        self.id = id
        self.recurrence = recurrence
        self.currentItemID = currentItemID
        self.currentDue = currentDue
        self.pendingFollowUp = pendingFollowUp
    }
}

public struct CalendarSetting: MaatRecord {
    public static var kind: RecordKind { .calendarSetting }

    public var id: MaatID
    public var calendarID: String
    public var isFixed: Bool

    public init(id: MaatID, calendarID: String, isFixed: Bool) {
        self.id = id
        self.calendarID = calendarID
        self.isFixed = isFixed
    }
}

public struct WorkSession: MaatRecord {
    public static var kind: RecordKind { .workSession }

    public var id: MaatID
    public var blockItemID: MaatID?
    public var plannedMinutes: Int?
    public var createdAt: Date

    public init(id: MaatID, blockItemID: MaatID? = nil, plannedMinutes: Int? = nil, createdAt: Date) {
        self.id = id
        self.blockItemID = blockItemID
        self.plannedMinutes = plannedMinutes
        self.createdAt = createdAt
    }
}

public struct SessionEvent: MaatRecord {
    public static var kind: RecordKind { .sessionEvent }

    public var id: MaatID
    public var sessionID: MaatID
    public var kind: SessionEventKind
    public var taskItemID: MaatID?
    public var at: Date
    public var deviceID: String

    public init(
        id: MaatID,
        sessionID: MaatID,
        kind: SessionEventKind,
        taskItemID: MaatID? = nil,
        at: Date,
        deviceID: String
    ) {
        self.id = id
        self.sessionID = sessionID
        self.kind = kind
        self.taskItemID = taskItemID
        self.at = at
        self.deviceID = deviceID
    }
}

public struct ModelAccessPolicy: MaatRecord {
    public static var kind: RecordKind { .accessPolicy }

    /// Feste ID der einzigen Freigabe (6D616174-0000-4000-8000-000000000001).
    public static let singletonID = MaatID(UUID(uuid: (
        0x6D, 0x61, 0x61, 0x74, 0x00, 0x00, 0x40, 0x00,
        0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01
    )))

    /// Fest `ModelAccessPolicy.singletonID`.
    public var id: MaatID
    public var allowedCalendarIDs: Set<String>
    public var allowedActions: Set<ModelAction>
    public var updatedAt: Date

    public init(id: MaatID, allowedCalendarIDs: Set<String>, allowedActions: Set<ModelAction>, updatedAt: Date) {
        self.id = id
        self.allowedCalendarIDs = allowedCalendarIDs
        self.allowedActions = allowedActions
        self.updatedAt = updatedAt
    }
}

public struct Proposal: MaatRecord {
    public static var kind: RecordKind { .proposal }

    public var id: MaatID
    public var origin: ToolOrigin
    public var createdAt: Date
    public var status: ProposalStatus
    public var actions: [ProposedAction]
    public var conversationID: MaatID?

    public init(
        id: MaatID,
        origin: ToolOrigin,
        createdAt: Date,
        status: ProposalStatus,
        actions: [ProposedAction],
        conversationID: MaatID? = nil
    ) {
        self.id = id
        self.origin = origin
        self.createdAt = createdAt
        self.status = status
        self.actions = actions
        self.conversationID = conversationID
    }
}

public struct Conversation: MaatRecord {
    public static var kind: RecordKind { .conversation }

    public var id: MaatID
    public var title: String
    public var createdAt: Date
    public var selection: ModelSelection

    public init(id: MaatID, title: String, createdAt: Date, selection: ModelSelection) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.selection = selection
    }
}

public struct ChatMessage: MaatRecord {
    public static var kind: RecordKind { .chatMessage }

    public var id: MaatID
    public var conversationID: MaatID
    public var index: Int
    public var role: ChatRole
    public var parts: [ChatPart]
    public var origin: ModelSelection?
    public var opaque: Data?

    public init(
        id: MaatID,
        conversationID: MaatID,
        index: Int,
        role: ChatRole,
        parts: [ChatPart],
        origin: ModelSelection? = nil,
        opaque: Data? = nil
    ) {
        self.id = id
        self.conversationID = conversationID
        self.index = index
        self.role = role
        self.parts = parts
        self.origin = origin
        self.opaque = opaque
    }
}

public struct ProviderConfig: MaatRecord {
    public static var kind: RecordKind { .providerConfig }

    public var id: MaatID
    public var kind: ProviderKind
    public var name: String
    public var baseURL: URL
    /// Nennt nur den Keychain-Eintrag, nie das Geheimnis.
    public var credentialAccount: String?
    public var defaultModelID: String?

    public init(
        id: MaatID,
        kind: ProviderKind,
        name: String,
        baseURL: URL,
        credentialAccount: String? = nil,
        defaultModelID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.baseURL = baseURL
        self.credentialAccount = credentialAccount
        self.defaultModelID = defaultModelID
    }
}

public struct AppSetting: MaatRecord {
    public static var kind: RecordKind { .appSetting }

    public var id: MaatID
    public var key: String
    public var value: String

    public init(id: MaatID, key: String, value: String) {
        self.id = id
        self.key = key
        self.value = value
    }
}
