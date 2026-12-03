import Foundation
import NotiflyCore

@available(iOSApplicationExtension, unavailable)
enum PopupSegmentation {
    static func compileEventPredicates(conditions: Any?, filters: Any?) -> PreparedEventPredicates {
        let input = EventPredicateInput(
            legacyEventName: nil,
            nameConditions: bridgeValue(conditions),
            parameterFilters: bridgeValue(filters)
        )
        return SegmentEvaluatorKt.compileEventPredicates(wire: input)
    }

    static func eventNames(in wire: [String: Any]) -> Set<String> {
        let groups = wire["groups"] as? [Any] ?? []
        let conditions = groups.flatMap { group in
            (group as? [String: Any])?["conditions"] as? [Any] ?? []
        }
        return Set(conditions.compactMap { value in
            guard let condition = value as? [String: Any], condition["unit"] as? String == "event" else {
                return nil
            }
            return condition["event"] as? String
        })
    }

    static func context(
        userData: UserData,
        identity: StoredIdentity?,
        event: EventSnapshot,
        eventHistory: [String: EventHistory],
        at evaluationTime: Date
    ) -> EvaluationContext {
        var metadata: [String: Any] = [:]
        metadata["external_user_id"] = identity?.externalUserID
        metadata["random_bucket_number"] = userData.randomBucketNumber

        var device: [String: Any] = [
            "platform": userData.platform,
            "os_version": userData.osVersion,
            "sdk_type": userData.sdkType
        ]
        device["app_version"] = userData.appVersion
        device["sdk_version"] = userData.sdkVersion

        return EvaluationContext(
            evaluationAt: Int64(evaluationTime.timeIntervalSince1970 * 1000),
            user: AttributeSnapshot(values: bridgeRecord(userData.userProperties), unavailableKeys: []),
            userMetadata: AttributeSnapshot(
                values: metadata, unavailableKeys: identity == nil ? ["external_user_id"] : []
            ),
            device: AttributeSnapshot(values: device, unavailableKeys: []),
            event: event,
            eventHistory: eventHistory
        )
    }

    // Kotlin map lookups use null for JSON null. Preserve array positions, including null groups.
    static func bridgeRecord(_ values: [String: Any?]) -> [String: Any] {
        values.compactMapValues(bridgeValue)
    }

    private static func bridgeValue(_ value: Any?) -> Any? {
        guard let value = value else { return nil }
        if let record = value as? [String: Any?] {
            return bridgeRecord(record)
        }
        if let array = value as? [Any?] {
            return array.map { bridgeValue($0) ?? NSNull() }
        }
        // The JSON decoder can also surface a wrapped Swift nil inside Any.
        return value as AnyObject is NSNull ? nil : value
    }
}
