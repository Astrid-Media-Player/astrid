//
//  ContentRatingCatalog.swift
//  Astrid
//
//  Authoritative classification guidance adapted from the issuing bodies'
//  published rating definitions:
//
//  - BBFC (United Kingdom): https://www.bbfc.co.uk/our-age-ratings and
//    https://www.bbfc.co.uk/using-a-bbfc-age-rating/exhibitors
//  - MPA / CARA (United States): https://www.motionpictures.org/film-ratings/
//    and https://www.filmratings.com/resources-faq/
//  - FSK (Germany): https://www.fsk.de/english/ and
//    https://www.fsk.de/familien/
//  - Australian Classification Board: https://www.classification.gov.au/
//    (film ratings guidance and annual reports)
//  - TV Parental Guidelines Monitoring Board (United States):
//    https://www.tvguidelines.org/ratings.html and
//    https://www.tvguidelines.org/faqs.html
//
//  Each entry describes only its own system. There are deliberately no
//  cross-system equivalences: shared labels such as PG or 12 resolve to every
//  system that actually uses them, and are reported as ambiguous.
//

import Foundation

nonisolated enum ContentRatingCatalog {
    struct SystemInfo: Sendable {
        let authority: String
        let country: String
        let medium: ContentRatingMedium
    }

    static func systemInfo(for system: ContentRatingSystem) -> SystemInfo {
        switch system {
        case .bbfc:
            return SystemInfo(
                authority: "British Board of Film Classification (BBFC)",
                country: "United Kingdom",
                medium: .film)
        case .mpa:
            return SystemInfo(
                authority: "Motion Picture Association (MPA)",
                country: "United States",
                medium: .film)
        case .fsk:
            return SystemInfo(
                authority: "Freiwillige Selbstkontrolle der Filmwirtschaft (FSK)",
                country: "Germany",
                medium: .film)
        case .acb:
            return SystemInfo(
                authority: "Australian Classification Board (ACB)",
                country: "Australia",
                medium: .film)
        case .usTv:
            return SystemInfo(
                authority: "TV Parental Guidelines Monitoring Board",
                country: "United States",
                medium: .television)
        }
    }

    static let entries: [ContentRatingCatalogEntry] = bbfc + mpa + fsk + acb + usTV

    // MARK: - BBFC (United Kingdom, film/video)

    private static let bbfc: [ContentRatingCatalogEntry] = [
        .init(
            system: .bbfc, classification: "U",
            summary: "Suitable for all ages, though not all U-rated titles are aimed at children.",
            guidance: "Suitable for all ages.",
            enforcement: .advisory),
        .init(
            system: .bbfc, classification: "PG",
            summary: "General viewing, but some scenes may not suit young children.",
            guidance: "Parental guidance recommended.",
            enforcement: .advisory),
        .init(
            system: .bbfc, classification: "12A",
            summary: "Cinema rating. Not generally suitable for children under 12.",
            minimumAge: 12,
            restriction: "Cinema admission: no one under 12 may attend unless accompanied by an adult.",
            enforcement: .legal),
        .init(
            system: .bbfc, classification: "12",
            summary: "For audiences 12 and over. Not generally suitable for children under 12.",
            minimumAge: 12,
            restriction: "No one under 12 may rent or buy a 12-rated video.",
            enforcement: .legal),
        .init(
            system: .bbfc, classification: "15",
            summary: "For audiences 15 and over.",
            minimumAge: 15,
            restriction: "No one under 15 may see a 15-rated film in a cinema or rent or buy a 15-rated video.",
            enforcement: .legal),
        .init(
            system: .bbfc, classification: "18",
            summary: "For adults 18 and over.",
            minimumAge: 18,
            restriction: "No one under 18 may see an 18-rated film in a cinema or rent or buy an 18-rated video.",
            enforcement: .legal),
        .init(
            system: .bbfc, classification: "R18",
            summary: "Legally restricted. Mainly for explicit sex or strong fetish material involving adults.",
            minimumAge: 18,
            restriction: "Adults only. Shown only in specially licensed cinemas and sold only in licensed sex shops. Not by mail order.",
            enforcement: .legal)
    ]

    // MARK: - MPA / CARA (United States, film)

    private static let mpa: [ContentRatingCatalogEntry] = [
        .init(
            system: .mpa, classification: "G",
            summary: "Suitable for all ages. Nothing that would offend parents for viewing by children.",
            guidance: "Suitable for all ages.",
            enforcement: .advisory),
        .init(
            system: .mpa, classification: "PG",
            summary: "Parental guidance suggested. Some material may not suit young children.",
            guidance: "Parental guidance recommended.",
            enforcement: .advisory),
        .init(
            system: .mpa, classification: "PG-13",
            summary: "Parents strongly cautioned. Some material may be inappropriate for children under 13.",
            enforcement: .advisory),
        .init(
            system: .mpa, classification: "R",
            summary: "Restricted. Contains some adult material.",
            restriction: "Under 17 requires accompanying parent or adult guardian in cinemas.",
            enforcement: .voluntaryCinema),
        .init(
            system: .mpa, classification: "NC-17",
            summary: "Clearly adult. No one 17 and under is admitted.",
            minimumAge: 18,
            restriction: "No one 17 and under admitted, even with an adult.",
            enforcement: .voluntaryCinema)
    ]

    // MARK: - FSK (Germany, film/series/media)

    private static let fsk: [ContentRatingCatalogEntry] = [
        .init(
            system: .fsk, classification: "FSK 0", aliases: ["0", "FSK ab 0", "ab 0"],
            summary: "Suitable for all ages. No age restriction.",
            enforcement: .legal),
        .init(
            system: .fsk, classification: "FSK 6", aliases: ["6", "FSK ab 6", "ab 6"],
            summary: "Suitable for ages 6 and over.",
            minimumAge: 6,
            restriction: "Legally restricted to ages 6 and over.",
            enforcement: .legal),
        .init(
            system: .fsk, classification: "FSK 12", aliases: ["12", "FSK ab 12", "ab 12"],
            summary: "Suitable for ages 12 and over.",
            minimumAge: 12,
            restriction: "Legally restricted to ages 12 and over. At the cinema, children aged 6 "
                + "and over may attend when accompanied by a parent or adult guardian.",
            enforcement: .legal),
        .init(
            system: .fsk, classification: "FSK 16", aliases: ["16", "FSK ab 16", "ab 16"],
            summary: "Suitable for ages 16 and over.",
            minimumAge: 16,
            restriction: "Legally restricted to ages 16 and over.",
            enforcement: .legal),
        .init(
            system: .fsk, classification: "FSK 18", aliases: ["18", "FSK ab 18", "ab 18"],
            summary: "For adults 18 and over only.",
            minimumAge: 18,
            restriction: "Legally restricted to ages 18 and over.",
            enforcement: .legal)
    ]

    // MARK: - Australian Classification Board (Australia, film)

    private static let acb: [ContentRatingCatalogEntry] = [
        .init(
            system: .acb, classification: "G",
            summary: "General. Very mild content, suitable for everyone.",
            enforcement: .advisory),
        .init(
            system: .acb, classification: "PG",
            summary: "Parental guidance. Mild content, not recommended for people under 15 "
                + "without a parent or guardian.",
            guidance: "Parental guidance recommended.",
            enforcement: .advisory),
        .init(
            system: .acb, classification: "M",
            summary: "Mature. Moderate content, recommended for ages 15 and over.",
            guidance: "Recommended for ages 15 and over.",
            minimumAge: 15,
            enforcement: .advisory),
        .init(
            system: .acb, classification: "MA 15+",
            summary: "Mature Accompanied. Strong content, not suitable for people under 15.",
            minimumAge: 15,
            restriction: "Legally restricted to people 15 and over. Under-15s may enter a cinema "
                + "only with a parent or adult guardian.",
            enforcement: .legal),
        .init(
            system: .acb, classification: "R 18+",
            summary: "Restricted. High-impact content, for adults only.",
            minimumAge: 18,
            restriction: "Legally restricted to people 18 and over. ID may be required.",
            enforcement: .legal),
        .init(
            system: .acb, classification: "X 18+",
            summary: "Restricted. Explicit sex between adults.",
            minimumAge: 18,
            restriction: "Legally restricted to adults 18 and over. Sold or hired only in the "
                + "ACT and Northern Territory.",
            enforcement: .legal),
        .init(
            system: .acb, classification: "RC",
            summary: "Refused Classification. Not allowed in Australia.",
            restriction: "Cannot legally be shown, sold or hired in Australia.",
            enforcement: .legal)
    ]

    // MARK: - US TV Parental Guidelines (United States, television)

    private static let usTV: [ContentRatingCatalogEntry] = [
        .init(
            system: .usTv, classification: "TV-Y",
            summary: "All Children. Designed for all children.",
            enforcement: .advisory),
        .init(
            system: .usTv, classification: "TV-Y7",
            summary: "Directed to Older Children. Designed for children 7 and over.",
            guidance: "Designed for ages 7 and over.",
            minimumAge: 7,
            enforcement: .advisory),
        .init(
            system: .usTv, classification: "TV-Y7-FV",
            summary: "Directed to Older Children: Fantasy Violence. Designed for children 7 and "
                + "over; may include fantasy violence that is more intense than other TV-Y7 programs.",
            guidance: "Designed for ages 7 and over.",
            minimumAge: 7,
            enforcement: .advisory),
        .init(
            system: .usTv, classification: "TV-G",
            summary: "General Audience. Most parents would find this suitable for all ages.",
            enforcement: .advisory),
        .init(
            system: .usTv, classification: "TV-PG",
            summary: "Parental Guidance Suggested. Some material may not suit younger children.",
            guidance: "Parental guidance recommended.",
            enforcement: .advisory),
        .init(
            system: .usTv, classification: "TV-14",
            summary: "Parents Strongly Cautioned. Some material may not suit children under 14.",
            enforcement: .advisory),
        .init(
            system: .usTv, classification: "TV-MA",
            summary: "Mature Audience Only. Designed for adults and may not suit children under 17.",
            enforcement: .advisory)
    ]
}
