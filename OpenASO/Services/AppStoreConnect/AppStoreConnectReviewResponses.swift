import Foundation

// What App Store Connect sends and gets.

struct AppStoreConnectApp: Decodable, Equatable, Sendable {
    private struct Attributes: Decodable, Equatable {
        let bundleId: String?
    }

    /// The same number as in the App Store.
    let id: String
    private let attributes: Attributes?

    var bundleID: String? { attributes?.bundleId }
}

struct AppStoreConnectReviewResponseValue: Equatable, Sendable {
    let id: String
    let body: String
    let state: String?
    let lastModifiedDate: Date
}

struct AppStoreConnectAppsResponse: Decodable {
    let data: [AppStoreConnectApp]
    let links: AppStoreConnectLinks?
}

/// Several reviews, or the one that was asked for, with the replies to them.
struct AppStoreConnectReviewsResponse: Decodable {
    let data: [AppStoreConnectReviewResource]
    let links: AppStoreConnectLinks?
    private let responses: [AppStoreConnectReviewResponseResource]

    private enum CodingKeys: CodingKey {
        case data, included, links
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let review = try? container.decode(AppStoreConnectReviewResource.self, forKey: .data) {
            data = [review]
        } else {
            data = try container.decode([AppStoreConnectReviewResource].self, forKey: .data)
        }
        links = try container.decodeIfPresent(AppStoreConnectLinks.self, forKey: .links)
        responses = (try container.decodeIfPresent([AppStoreConnectIncludedResource].self, forKey: .included) ?? [])
            .compactMap { if case .response(let response) = $0 { response } else { nil } }
    }

    /// The review can name its reply, or the reply its review.
    var responsesByReviewID: [String: AppStoreConnectReviewResponseResource] {
        let reviewIDs = Dictionary(
            data.compactMap { review in review.relationships?.response?.data.map { ($0.id, review.id) } },
            uniquingKeysWith: { first, _ in first }
        )
        return Dictionary(
            responses.compactMap { response in
                (response.relationships?.review?.data?.id ?? reviewIDs[response.id]).map { ($0, response) }
            },
            uniquingKeysWith: { first, _ in first }
        )
    }
}

struct AppStoreConnectReviewPage {
    let reviews: [AppStorefrontReviewResult]
    let nextURL: URL?
}

struct AppStoreConnectLinks: Decodable {
    let next: String?
}

struct AppStoreConnectReviewResource: Decodable {
    let id: String
    let attributes: Attributes
    let relationships: Relationships?

    struct Relationships: Decodable {
        let response: AppStoreConnectRelationship?
    }

    struct Attributes: Decodable {
        let rating: Int?
        let title: String?
        let body: String?
        let reviewerNickname: String?
        let createdDate: Date?
        let territory: String?
        let appVersionString: String?
    }
}

enum AppStoreConnectIncludedResource: Decodable {
    case response(AppStoreConnectReviewResponseResource)
    case unsupported

    private enum CodingKeys: String, CodingKey {
        case type
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decode(String.self, forKey: .type) == "customerReviewResponses" {
            self = .response(try AppStoreConnectReviewResponseResource(from: decoder))
        } else {
            self = .unsupported
        }
    }
}

struct AppStoreConnectReviewResponseEnvelope: Decodable {
    let data: AppStoreConnectReviewResponseResource
}

struct AppStoreConnectReviewResponseResource: Decodable {
    let id: String
    let attributes: Attributes
    let relationships: Relationships?

    struct Attributes: Decodable {
        let responseBody: String?
        let state: String?
        let lastModifiedDate: Date?
    }

    struct Relationships: Decodable {
        let review: AppStoreConnectRelationship?
    }
}

struct AppStoreConnectRelationship: Decodable {
    struct Resource: Decodable {
        let id: String
    }

    let data: Resource?
}

struct AppStoreConnectCreateResponseRequest: Encodable {
    let data: DataResource

    init(reviewID: String, body: String) {
        self.data = DataResource(
            attributes: Attributes(responseBody: body),
            relationships: Relationships(
                review: ReviewRelationship(data: RelationshipData(type: "customerReviews", id: reviewID))
            )
        )
    }

    struct DataResource: Encodable {
        let type = "customerReviewResponses"
        let attributes: Attributes
        let relationships: Relationships
    }

    struct Attributes: Encodable {
        let responseBody: String
    }

    struct Relationships: Encodable {
        let review: ReviewRelationship
    }

    struct ReviewRelationship: Encodable {
        let data: RelationshipData
    }

    struct RelationshipData: Encodable {
        let type: String
        let id: String
    }
}
