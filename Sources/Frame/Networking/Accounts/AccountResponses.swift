//
//  File.swift
//  Frame-iOS
//
//  Created by Frame Payments on 1/14/26.
//

import Foundation

/// Response model namespace for Accounts API calls.
public class AccountResponses {
    /// Paginated response returned when listing accounts.
    public struct ListAccountsResponse: Codable {
        /// Pagination and request metadata for the response.
        @Lenient public private(set) var meta: FrameMetadata?
        /// The array of accounts returned by the request.
        @Lenient public private(set) var data: [FrameObjects.Account]?
    }

    /// Response returned when creating a Plaid Link token.
    public struct PlaidLinkTokenResponse: Codable {
        /// The Plaid Link token used to initialise the Plaid Link flow.
        public let linkToken: String

        enum CodingKeys: String, CodingKey {
            case linkToken = "link_token"
        }
    }

    /// Response returned when creating a Quiltt bank-link session.
    public struct BankLinkSessionResponse: Codable {
        /// The token passed to the Quiltt Connector authenticate call.
        public let sessionToken: String
        /// The Connector identifier passed to the Connector connect call. Not a secret.
        public let connectorId: String
        /// Unix timestamp (seconds) when the session expires.
        public let expiresAt: Int
        /// The connection to reconnect, or `nil` when linking a new bank.
        public let connectionId: String?

        enum CodingKeys: String, CodingKey {
            case sessionToken = "session_token"
            case connectorId = "connector_id"
            case expiresAt = "expires_at"
            case connectionId = "connection_id"
        }
    }
}
