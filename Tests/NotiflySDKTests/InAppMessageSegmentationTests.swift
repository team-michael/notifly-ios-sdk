import XCTest
@testable import notifly_sdk

@available(iOSApplicationExtension, unavailable)
final class InAppMessageSegmentationTests: XCTestCase {
    func testMissingUserPropertyMatchesNotInclude() {
        let manager = makeManager(campaigns: [campaign(id: "missing", segment: [
            "groups": [["conditions": [[
                "unit": "user", "attribute": "tags", "operator": "NOT_INCLUDE",
                "valueType": "TEXT", "value": "vip"
            ]]]]
        ])])

        trigger(manager, eventName: "purchase")

        XCTAssertEqual(manager.getScheduledCampaignIds(), ["missing"])
    }

    func testMalformedConditionDoesNotBroadenItsGroupOrDiscardValidSibling() {
        let matchesGold: [String: Any] = [
            "unit": "user", "attribute": "tier", "operator": "=", "valueType": "TEXT", "value": "gold",
            "useEventParamsAsConditionValue": false
        ]
        let matchesSilver: [String: Any] = [
            "unit": "user", "attribute": "tier", "operator": "=", "valueType": "TEXT", "value": "silver",
            "useEventParamsAsConditionValue": false
        ]
        let malformed = ["unit": "unknown", "operator": "IS_NULL"]
        let manager = makeManager(campaigns: [
            campaign(id: "invalid-group", segment: ["groups": [["conditions": [matchesGold, malformed]]]]),
            campaign(id: "valid-sibling", segment: ["groups": [42, ["conditions": [matchesGold]]]]),
            campaign(id: "nonmatching-sibling", segment: ["groups": [42, ["conditions": [matchesSilver]]]])
        ], properties: ["tier": "gold"])

        trigger(manager, eventName: "purchase")

        XCTAssertEqual(manager.getScheduledCampaignIds(), ["valid-sibling"])
    }

    func testInvalidTriggerFilterDoesNotScheduleCampaign() {
        var wire = campaign(id: "invalid-filter", segment: ["groups": []])
        wire["triggering_event_filters"] = "invalid"
        let manager = makeManager(campaigns: [wire])

        trigger(manager, eventName: "purchase")

        XCTAssertTrue(manager.getScheduledCampaignIds().isEmpty)
    }

    func testCancelEventMatchesMissingParameterForIsNull() {
        var wire = campaign(id: "cancel", segment: ["groups": []])
        wire["cancellation_conditions"] = [[["type": "event_name", "operator": "=", "operand": "cancel"]]]
        wire["cancellation_event_filters"] = [[["key": "reason", "operator": "IS_NULL"]]]
        let manager = makeManager(campaigns: [wire])
        trigger(manager, eventName: "purchase")
        XCTAssertEqual(manager.getScheduledCampaignIds(), ["cancel"])

        trigger(manager, eventName: "cancel", parameters: ["reason": "changed-mind"])
        XCTAssertEqual(manager.getScheduledCampaignIds(), ["cancel"])
        trigger(manager, eventName: "cancel")

        XCTAssertTrue(manager.getScheduledCampaignIds().isEmpty)
    }

    func testCancelEventUsesOrGroupsAndRequiresMatchingEventName() {
        var wire = campaign(id: "cancel", segment: ["groups": []])
        wire["cancellation_conditions"] = [
            [["type": "event_name", "operator": "=", "operand": "refund"]],
            [["type": "event_name", "operator": "=", "operand": "cancel"]]
        ]
        wire["cancellation_event_filters"] = [
            [["key": "reason", "operator": "=", "value_type": "TEXT", "value": "error"]],
            [["key": "reason", "operator": "=", "value_type": "TEXT", "value": "duplicate"]]
        ]
        let manager = makeManager(campaigns: [wire])
        trigger(manager, eventName: "purchase")
        trigger(manager, eventName: "cancelled", parameters: ["reason": "duplicate"])
        XCTAssertEqual(manager.getScheduledCampaignIds(), ["cancel"])
        trigger(manager, eventName: "cancel", parameters: ["reason": "unknown"])
        XCTAssertEqual(manager.getScheduledCampaignIds(), ["cancel"])
        trigger(manager, eventName: "cancel", parameters: ["reason": "duplicate"])

        XCTAssertTrue(manager.getScheduledCampaignIds().isEmpty)
    }

    func testAbsentAndNullCancellationConditionsLeaveCampaignScheduled() {
        let absent = campaign(id: "absent", segment: ["groups": []])
        var null = campaign(id: "null", segment: ["groups": []])
        null["cancellation_conditions"] = NSNull()
        let manager = makeManager(campaigns: [absent, null])
        trigger(manager, eventName: "purchase")
        trigger(manager, eventName: "cancel")

        XCTAssertEqual(Set(manager.getScheduledCampaignIds()), ["absent", "null"])
    }

    func testJsonNullFilterLeavesTriggerUnrestricted() throws {
        var wire = campaign(id: "null-filter", segment: ["groups": []])
        let fields = try XCTUnwrap(NotiflyAnyCodable.parseJsonString(#"{"triggering_event_filters":null}"#))
        wire.merge(fields) { _, value in value }
        let manager = makeManager(campaigns: [wire])

        trigger(manager, eventName: "purchase")

        XCTAssertEqual(manager.getScheduledCampaignIds(), ["null-filter"])
    }

    func testFoundationBooleanAndExplicitNullReachTheSharedEvaluator() throws {
        let segment = try XCTUnwrap(NotiflyAnyCodable.parseJsonString("""
            {"group_operator":null,"groups":[{"condition_operator":null,"conditions":[
                {"unit":"user","attribute":"subscribed","operator":"=","valueType":"BOOL","value":true,
                 "useEventParamsAsConditionValue":false},
                {"unit":"user","attribute":"tier","operator":"IS_NULL"},
                {"unit":"user","attribute":"label","operator":"=","valueType":"TEXT",
                 "useEventParamsAsConditionValue":true,"comparison_parameter":"label"}
            ]}]}
            """))
        var wire = campaign(id: "bridged", segment: segment)
        wire["triggering_event_filters"] = [[["key": "item_id", "operator": "IS_NULL"]]]
        let properties = try XCTUnwrap(NotiflyAnyCodable.parseJsonString("""
            {"subscribed":true,"tier":null,"label":"1"}
            """))
        let manager = makeManager(campaigns: [wire], properties: properties)
        trigger(manager, eventName: "purchase", parameters: ["item_id": NSNull(), "label": NSNumber(value: true)])
        XCTAssertTrue(manager.getScheduledCampaignIds().isEmpty)
        trigger(manager, eventName: "purchase", parameters: ["item_id": NSNull(), "label": NSNumber(value: 1)])

        XCTAssertEqual(manager.getScheduledCampaignIds(), ["bridged"])
    }

    func testCurrentEventCountsOnceOnItsKoreanCalendarDay() throws {
        let segment: [String: Any] = ["groups": [["conditions": [[
            "unit": "event", "event": "purchase", "operator": "=", "valueType": "INT",
            "event_condition_type": "count X in Y days", "value": 1, "secondary_value": 0
        ]]]]]
        let manager = makeManager(campaigns: [campaign(id: "current-once", segment: segment)])
        manager.userStateManager.eventData = EventData(from: [[
            "name": "purchase", "dt": "2026-11-30", "count": 12, "event_params": [:]
        ]])
        let midnightInSeoul = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-30T15:00:00Z"))
        manager.userStateManager.incrementEic(
            eventName: "purchase", eventParams: nil, segmentationEventParamKeys: nil, at: midnightInSeoul
        )
        manager.mayTriggerInAppMessage(eventName: "purchase", eventParams: nil, at: midnightInSeoul)

        XCTAssertEqual(manager.getScheduledCampaignIds(), ["current-once"])
    }

    func testCurrentEventSatisfiesLifetimeCountDecodedFromJson() throws {
        let segment = try XCTUnwrap(NotiflyAnyCodable.parseJsonString("""
            {"group_operator":"OR","groups":[{"condition_operator":"AND","conditions":[{
                "unit":"event","attribute":"value","operator":"=","valueType":"INT","value":1,
                "useEventParamsAsConditionValue":false,"event":"purchase","event_condition_type":"count X"
            }]}]}
            """))
        let manager = makeManager(campaigns: [campaign(id: "lifetime-once", segment: segment)])
        let occurrenceTime = Date()
        manager.userStateManager.incrementEic(
            eventName: "purchase", eventParams: nil, segmentationEventParamKeys: nil, at: occurrenceTime
        )
        manager.mayTriggerInAppMessage(eventName: "purchase", eventParams: nil, at: occurrenceTime)

        XCTAssertEqual(manager.getScheduledCampaignIds(), ["lifetime-once"])
    }

    func testAbsentCountRowsStillMatchZeroForReferencedEvent() {
        let segment: [String: Any] = ["groups": [["conditions": [[
            "unit": "event", "event": "refund", "operator": "=", "valueType": "INT",
            "event_condition_type": "count X", "value": 0
        ]]]]]
        let manager = makeManager(campaigns: [campaign(id: "zero", segment: segment)])
        trigger(manager, eventName: "purchase")

        XCTAssertEqual(manager.getScheduledCampaignIds(), ["zero"])
    }

    private func makeManager(
        campaigns: [[String: Any]], properties: [String: Any] = [:]
    ) -> InAppMessageManager {
        let manager = InAppMessageManager(owner: "user", projectId: "test", getUserID: { "user" })
        manager.userStateManager.campaignData = CampaignData(from: campaigns)
        manager.userStateManager.userData = UserData(data: ["user_properties": properties])
        addTeardownBlock {
            for id in manager.getScheduledCampaignIds() { manager.descheduleInAppMessage(campaignId: id) }
        }
        return manager
    }

    private func trigger(_ manager: InAppMessageManager, eventName: String, parameters: [String: Any]? = nil) {
        manager.mayTriggerInAppMessage(eventName: eventName, eventParams: parameters)
    }

    private func campaign(id: String, segment: [String: Any]) -> [String: Any] {
        [
            "id": id,
            "channel": "in-app-message",
            "status": 1,
            "testing": false,
            "updated_at": "2026-11-30T00:00:00Z",
            "delay": 60,
            "segment_type": "condition",
            "segment_info": segment,
            "message": [
                "html_url": "https://example.com/popup",
                "modal_properties": ["template_name": "popup"]
            ],
            "triggering_conditions": [[["type": "event_name", "operator": "=", "operand": "purchase"]]]
        ]
    }
}
