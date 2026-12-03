import Foundation
import NotiflyCore

//
//  InAppMessage.swift
//  notifly-ios-sdk
//
//  Created by 김대성 on 2023/06/12.
//
@available(iOSApplicationExtension, unavailable)
struct UserData {

    var userProperties: [String: Any]
    var campaignHiddenUntil: [String: Int]
    var randomBucketNumber: Int?
    var platform: String
    var osVersion: String
    var appVersion: String?
    var sdkVersion: String?
    var sdkType: String

    init(data: [String: Any]) {
        userProperties = (data["user_properties"] as? [String: Any]) ?? [:]
        campaignHiddenUntil = (data["campaign_hidden_until"] as? [String: Int]) ?? [:]
        platform = AppHelper.getDevicePlatform()
        osVersion = AppHelper.getiOSVersion()
        appVersion = AppHelper.getAppVersion()
        sdkVersion = NotiflyHelper.getSdkVersion()
        sdkType = NotiflyHelper.getSdkType()
        randomBucketNumber = NotiflyHelper.parseRandomBucketNumber(
            num: data["random_bucket_number"]
        )
    }

    static func merge(p1: UserData, p2: UserData) -> UserData {
        var mergedUserProperties: [String: Any] = [:]
        var mergedCampaignHiddenUntil: [String: Int] = [:]
        mergedUserProperties.merge(p2.userProperties) { _, new in new }
        mergedUserProperties.merge(p1.userProperties) { _, new in new }
        mergedCampaignHiddenUntil.merge(p2.campaignHiddenUntil) { _, new in new }
        mergedCampaignHiddenUntil.merge(p1.campaignHiddenUntil) { _, new in new }
        return UserData(data: [
            "user_properties": mergedUserProperties,
            "campaign_hidden_until": mergedCampaignHiddenUntil,
            "random_bucket_number": p1.randomBucketNumber as Any
        ])
    }

    mutating func clear() {
        userProperties = [:]
        campaignHiddenUntil = [:]
    }

}

@available(iOSApplicationExtension, unavailable)
struct CampaignData {

    var inAppMessageCampaigns: [Campaign]

    init(from: [[String: Any]]) {
        inAppMessageCampaigns = from.compactMap { Campaign(from: $0) }
    }
}

@available(iOSApplicationExtension, unavailable)
struct EventData {

    var eventCounts: [String: EventIntermediateCount]
    init(from: [[String: Any]]) {
        eventCounts =
            from
            .compactMap { EventIntermediateCount(from: $0) }
            .reduce(into: [String: EventIntermediateCount]()) { result, eventIntermediateCount in
                let id = EventIntermediateCount.generateId(
                    eventName: eventIntermediateCount.name,
                    eventParams: eventIntermediateCount.eventParams,
                    segmentationEventParamKeys: eventIntermediateCount.eventParams.keys.sorted(),
                    dt: eventIntermediateCount.dt
                )
                if result[id] != nil {
                    result[id]?.addCount(count: eventIntermediateCount.count)
                }
                else {
                    result[id] = eventIntermediateCount
                }
            }
    }

    init(eventCounts: [String: EventIntermediateCount]) {
        self.eventCounts = eventCounts
    }

    static func merge(p1: EventData, p2: EventData) -> EventData {
        var mergedEventCounts: [String: EventIntermediateCount] = p1.eventCounts
        for (id, eventIntermediateCount) in p2.eventCounts {
            if mergedEventCounts[id] != nil {
                mergedEventCounts[id]?.addCount(count: eventIntermediateCount.count)
            }
            else {
                mergedEventCounts[id] = eventIntermediateCount
            }
        }
        return EventData(eventCounts: mergedEventCounts)
    }

    func segmentHistory(for names: Set<String>) -> [String: EventHistory] {
        guard !names.isEmpty else { return [:] }
        let counts = Dictionary(grouping: eventCounts.values.filter { names.contains($0.name) }, by: \.name)
        // User state has no coverage metadata. Preserve the existing count interpretation, including zero rows.
        return names.reduce(into: [:]) { history, name in
            let rows = (counts[name] ?? []).map { EventCountRow(kstDate: $0.dt, count: Int64($0.count)) }
            history[name] = EventHistory(rows: rows, allTime: true, coveredFrom: nil, coveredThrough: nil)
        }
    }

    mutating func clear() {
        eventCounts = [:]
    }
}

@available(iOSApplicationExtension, unavailable)
struct EventIntermediateCount {

    let name: String
    let dt: String
    var count: Int
    let eventParams: [String: Any]

    init?(from: [String: Any]) {
        guard let name = from["name"] as? String,
            let dt = from["dt"] as? String,
            let count = from["count"] as? Int,
            let eventParams = from["event_params"] as? [String: Any]
        else {
            return nil
        }
        self.name = name
        self.dt = dt
        self.count = count
        self.eventParams = eventParams
    }

    init(name: String, dt: String, count: Int, eventParams: [String: Any]) {
        self.name = name
        self.dt = dt
        self.count = count
        self.eventParams = eventParams
    }

    static func generateId(
        eventName: String,
        eventParams: [String: Any]?,
        segmentationEventParamKeys: [String]?,
        dt: String
    ) -> String {
        let eicID = eventName + InAppMessageConstant.eicIdSeparator + dt
        if let eventParams = eventParams,
            let selectedEventParams = EicHelper.selectEventParamsWithKeys(
                eventParams: eventParams,
                segmentationEventParamKeys: segmentationEventParamKeys
            ),
            let (selectedKey, selectedValue) = selectedEventParams.first
        {
            return eicID + InAppMessageConstant.eicIdSeparator + selectedKey
                + InAppMessageConstant.eicIdSeparator + String(describing: selectedValue)
        }

        return eicID + String(repeating: InAppMessageConstant.eicIdSeparator, count: 2)
    }

    mutating func addCount(count: Int) {
        self.count += count
    }
}

@available(iOSApplicationExtension, unavailable)
enum EicHelper {

    static func selectEventParamsWithKeys(
        eventParams: [String: Any]?,
        segmentationEventParamKeys: [String]?
    ) -> [String: Any?]? {
        if let segmentationEventParamKeys = segmentationEventParamKeys,
            let eventParams = eventParams,
            !segmentationEventParamKeys.isEmpty,
            eventParams.count > 0
        {
            let keyField = segmentationEventParamKeys[0]
            return [keyField: eventParams[keyField]]
        }
        return nil
    }
}

@available(iOSApplicationExtension, unavailable)
struct PostProcessConfigForSyncState {

    let merge: Bool
    let clear: Bool
}
