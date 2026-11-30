//
//  NotiflyValueComparator.swift
//  notifly-ios-sdk
//

import Foundation

@available(iOSApplicationExtension, unavailable)
enum NotiflyValueComparator {

    static func castToCGFloat(value: Any?) -> CGFloat? {
        switch value {
        case let value as Int:
            return CGFloat(value)
        case let value as Double:
            return CGFloat(value)
        case let value as Float:
            return CGFloat(value)
        default:
            return nil
        }
    }
}
