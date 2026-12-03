import Foundation

enum NotiflySdkConfig {

    static let sdkVersion: String = "2.10.0"
    static var sdkWrapperVersion: String?
    static let sdkType: String = "native"
    static var sdkWrapperType: SdkWrapperType?
}

enum NotiflyConstant {

    static let iosPlatform: String = "ios"
    static let projectIdRegex: String = "^[0-9a-fA-F]{32}$"

    /// Constants for the advertising push unsubscribe action.
    /// A payload containing `unsubscribe_url` is treated as an advertising push
    /// and exposes an unsubscribe action when the notification is expanded.
    enum AdPush {

        static let categoryIdentifier = "NOTIFLY_AD"
        static let unsubscribeActionIdentifier = "NOTIFLY_UNSUBSCRIBE"
        static let unsubscribeUrlKey = "unsubscribe_url"
        static let unsubscribeActionTitle = "수신거부"
    }

    enum EndPoint {

        static let trackEventEndPoint =
            "https://e.notifly.tech/records"
        static let syncStateEndPoint = "https://api.notifly.tech/user-state"
        static let authorizationEndPoint = "https://api.notifly.tech/authorize"
        static let streamEndPoint = "https://api.notifly.tech"
        static let popupRenderingEndPoint = "https://render.notifly.tech"
    }
}

enum TrackingConstant {

    enum HashNamespace {

        static let registeredUserID = UUID(uuidString: "ce7c62f9-e8ae-4009-8fd6-468e9581fa21")!
        static let unregisteredUserID = UUID(uuidString: "a6446dcf-c057-4de7-a360-56af8659d52f")!
        static let deviceID = UUID(uuidString: "830848b3-2444-467d-9cd8-3430d2738c57")!
    }

    enum Internal {

        // MARK: Session

        static let sessionStartEventName = "session_start"
        static let setDevicePropertiesEventName = "set_device_properties"

        static let setUserPropertiesEventName = "set_user_properties"
        static let removeUserPropertiesEventName = "remove_external_user_id"

        static let notiflyExternalUserID = "external_user_id"
        static let notiflyUserID = "notifly_user_id"
        static let previousNotiflyUserID = "previous_notifly_user_id"
        static let previousExternalUserID = "previous_external_user_id"

        static let pushClickEventName = "push_click"
        static let pushNotificationMessageShown = "push_delivered"
        static let inAppMessageShown = "in_app_message_show"
        static let inAppMessageCloseButtonClicked = "close_button_click"
        static let inAppMessageMainButtonClicked = "main_button_click"
        static let inAppMessageDontShowAgainButtonClicked = "hide_in_app_message_button_click"
        static let inAppMessageSurveySubmitButtonClicked = "survey_submit_button_click"
    }

    enum InternalUserPropertyKey {

        static let phoneNumber = "$phone_number"
        static let email = "$email"
        static let timezone = "$timezone"
    }
}

enum TimeConstant {

    static let oneMinuteInSeconds = 60
    static let oneHourInSeconds = 60 * oneMinuteInSeconds
    static let oneDayInSeconds = 24 * oneHourInSeconds
    static let oneWeekInSeconds = 7 * oneDayInSeconds
    static let oneMonthInSeconds = 30 * oneDayInSeconds

    enum TimestampUnit: Int {

        case second = 1
        case microsecond = 1_000_000
    }
}
