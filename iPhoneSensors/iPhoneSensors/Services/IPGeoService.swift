import Foundation

// MARK: - Public-IP egress + coarse IP geolocation
//
// Shared by the Network Toolbox and the GPS "no fix" fallback.
//
// PRIVACY: this is the only place the app contacts a third party. It is
// strictly user-initiated (never on launch, never in the background), nothing
// is stored or sent anywhere else, and the request carries no identifiers —
// only the device's public IP is inherently visible to the endpoint, exactly
// as with any web request. Callers must only invoke `lookup()` from an
// explicit user action (a "Run"/"Locate via IP" button).
//
// Sources:
//  • Cloudflare trace  — https://1.1.1.1/cdn-cgi/trace (key=value text): ip,
//    loc (country), colo (edge IATA code), http, tls, warp, gateway, sni …
//  • ipwho.is          — free, keyless HTTPS JSON IP geolocation: city, region,
//    lat/lon, ASN/ISP, timezone. Best effort; failure is non-fatal.

struct CloudflareTrace: Equatable {
    var fields: [String: String] = [:]
    var ip: String? { fields["ip"] }
    var country: String? { fields["loc"] }
    var colo: String? { fields["colo"] }
    /// "on" / "plus" when Cloudflare WARP is in use, "off" otherwise.
    var warp: String? { fields["warp"] }
    var tls: String? { fields["tls"] }
    var http: String? { fields["http"] }
}

struct IPGeolocation: Equatable {
    var ip: String?
    var city: String?
    var region: String?
    var country: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var asn: String?
    var isp: String?
    var org: String?
    var timezone: String?
    var raw: [String: String] = [:]

    var hasCoordinate: Bool { latitude != nil && longitude != nil }
}

struct IPGeoResult: Equatable {
    var trace: CloudflareTrace?
    var geo: IPGeolocation?
    var fetchedAt = Date()
    var errors: [String] = []
}

@MainActor
final class IPGeoService: ObservableObject {
    static let shared = IPGeoService()

    @Published private(set) var result: IPGeoResult?
    @Published private(set) var isLoading = false

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    /// User-initiated lookup. Runs the Cloudflare trace and the geolocation
    /// request concurrently; each failure is recorded but non-fatal.
    @discardableResult
    func lookup() async -> IPGeoResult {
        isLoading = true
        defer { isLoading = false }

        async let traceTask = fetchTrace()
        async let geoTask = fetchGeo()
        var out = IPGeoResult()
        switch await traceTask {
        case .success(let t): out.trace = t
        case .failure(let e): out.errors.append("Cloudflare trace: \(e.localizedDescription)")
        }
        switch await geoTask {
        case .success(let g): out.geo = g
        case .failure(let e): out.errors.append("IP geolocation: \(e.localizedDescription)")
        }
        out.fetchedAt = Date()
        result = out
        return out
    }

    nonisolated static func parseTrace(_ text: String) -> CloudflareTrace {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            fields[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        return CloudflareTrace(fields: fields)
    }

    private func fetchTrace() async -> Result<CloudflareTrace, Error> {
        // Try the anycast IP first (works even when DNS is broken), then the hostname.
        for urlString in ["https://1.1.1.1/cdn-cgi/trace", "https://www.cloudflare.com/cdn-cgi/trace"] {
            guard let url = URL(string: urlString) else { continue }
            do {
                let (data, _) = try await session.data(from: url)
                let trace = Self.parseTrace(String(decoding: data, as: UTF8.self))
                if trace.ip != nil { return .success(trace) }
            } catch {
                continue
            }
        }
        return .failure(URLError(.cannotConnectToHost))
    }

    private func fetchGeo() async -> Result<IPGeolocation, Error> {
        guard let url = URL(string: "https://ipwho.is/") else { return .failure(URLError(.badURL)) }
        do {
            let (data, _) = try await session.data(from: url)
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return .failure(URLError(.cannotParseResponse))
            }
            if let ok = obj["success"] as? Bool, ok == false {
                return .failure(URLError(.resourceUnavailable))
            }
            var g = IPGeolocation()
            g.ip = obj["ip"] as? String
            g.city = obj["city"] as? String
            g.region = obj["region"] as? String
            g.country = obj["country"] as? String
            g.countryCode = obj["country_code"] as? String
            g.latitude = (obj["latitude"] as? NSNumber)?.doubleValue
            g.longitude = (obj["longitude"] as? NSNumber)?.doubleValue
            if let conn = obj["connection"] as? [String: Any] {
                if let asn = conn["asn"] { g.asn = "AS\(asn)" }
                g.isp = conn["isp"] as? String
                g.org = conn["org"] as? String
            }
            if let tz = obj["timezone"] as? [String: Any] { g.timezone = tz["id"] as? String }
            for (k, v) in obj where !(v is [String: Any]) { g.raw[k] = "\(v)" }
            return .success(g)
        } catch {
            return .failure(error)
        }
    }
}
