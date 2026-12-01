# Brief (iOS)

> A native, offline-first iOS tech news and article reader built with **SwiftUI**, **SwiftData**, and **MVVM + Services**, powered by the live Hacker News Algolia REST API.

---

## Demo & Screenshots

<!-- Paste your video walkthrough link or drag-and-drop an MP4/MOV file directly into GitHub's README editor below -->
### Video Walkthrough

> **[Add Demo Video Link Here](#)** — *Record a walkthrough on Simulator or iPhone (feed discovery → bookmarking → Airplane Mode offline reading) and paste the video URL or upload an MP4 here.*

### Screenshots

<!-- Save screenshots into `docs/media/` or replace these paths with uploaded GitHub asset URLs -->
| Discover Feed | Offline Saved Library |
| :---: | :---: |
| ![Discover Feed](docs/media/01-discover-feed.png) | ![Saved Library](docs/media/02-saved-library.png) |

| Distraction-Free Reader | Comments & Offline Mode |
| :---: | :---: |
| ![Article Reader](docs/media/03-article-reader.png) | ![Comments & Offline Banner](docs/media/04-comments-offline.png) |

---

## Features

- **Infinite-Scroll Discovery:** Browse `Top` (live front page continuing seamlessly into recent popular stories), `Latest`, `Ask HN`, and `Show HN` feeds with prefetching, duplicate protection, pull-to-refresh, and inline pagination retry.
- **Debounced Search & Local Fallback:** Live keyword search (`Relevance` / `Newest`) clamped safely within Algolia limits, falling back to local search over cached tab feeds when offline.
- **True Offline Reading:** Bookmarking an article extracts readable content blocks (headings, paragraphs, blockquotes, monospace code blocks, lists, and images), stores images locally via container-safe relative paths in `Application Support`, and caches Hacker News comments for full offline reading.
- **Smart Queue & Connectivity Sync:** `NWPathMonitor` surfaces an offline/low-data banner, queues bookmarks saved offline, recovers interrupted downloads at launch, and automatically resumes downloads when connectivity returns.
- **Native Reader & Web Fallback:** Adjustable typography (`Compact`, `Standard`, `Large`) persisted via `UserDefaults`, collapsible nested comment threads, storage usage tracking with one-tap image cache cleanup, and an online-gated `SFSafariViewController` fallback.
- **Accessibility:** Dynamic Type scaling (`@ScaledMetric`), `44×44 pt` minimum interactive targets, and VoiceOver labels/actions across feed rows, saved cards, and comment threads.

---

## Tech Stack & Architecture

- **UI:** SwiftUI (`@Observable`, `NavigationStack`, `TabView`, `SFSafariViewController`)
- **Architecture:** **MVVM + Services** wired through a central `AppEnvironment` container
- **Persistence:** SwiftData (`@Model` entities + background `@ModelActor` worker) + file-backed `OfflineFileStore`
- **Networking & Parsing:** `URLSession`-backed `APIClient` + pure-Swift off-main-actor `HTMLContentExtractor`
- **API:** [Hacker News Algolia API](https://hn.algolia.com/api/v1) (no API key required)
- **Concurrency:** Swift 6.2 concurrency (`MainActor` default isolation + `@concurrent` background decoding, HTML parsing, and thumbnail decoding)
- **Testing:** `XCTest` (`BriefTests`) with protocol/actor mocks, in-memory SwiftData, and temporary file storage

---

## Project Structure

```text
Brief/
├── Brief/
│   ├── BriefApp.swift                 # App entry point injecting AppEnvironment
│   ├── ContentView.swift              # Root wrapper & Canvas preview
│   ├── App/
│   │   ├── AppEnvironment.swift       # Dependency container & lifecycle sync
│   │   └── MainTabView.swift          # Discover / Saved tabs + offline banner
│   ├── Models/                        # Unified Sendable models (Article, Feed, Offline)
│   ├── Core/
│   │   ├── Config/AppConfig.swift     # API endpoints, pagination & storage quotas
│   │   ├── Connectivity/              # NWPathMonitor status stream
│   │   ├── Networking/                # APIClient, Endpoint, JSONCoders, HNService
│   │   └── Offline/                   # HTMLContentExtractor, OfflineFileStore, SwiftData & download service
│   ├── Features/
│   │   ├── Feed/                      # FeedTabView, FeedTabViewModel, ArticleRowView, PaginationFooterView
│   │   ├── Saved/                     # SavedTabView, SavedTabViewModel, SavedArticleRowView
│   │   └── Reader/                    # ArticleReaderView, ArticleReaderViewModel, OfflineContentBlocksView, CommentThreadView, SafariWebView
│   └── SharedUI/                      # AppTheme, EmptyStateView, OfflineBannerView, OfflineStatusBadge
└── BriefTests/
    ├── Mocks/                         # MockURLSession, MockAPIClient, MockHNService, MockOfflineStorageService, MockNetworkMonitor
    └── *Tests.swift                   # 6 offline unit & integration test suites
```

---

## Getting Started

1. Clone the repository and open `Brief.xcodeproj` in **Xcode**:
   ```bash
   git clone https://github.com/Powder-03/Brief.git
   cd Brief
   open Brief.xcodeproj
   ```
2. Select an iOS Simulator (or physical device) and run (`⌘R`) — no API keys or extra packages are required.

### Running Tests

Run the offline unit and integration suite (`22` tests across `6` suites) from Xcode (`⌘U`) or the command line:

```bash
xcodebuild test \
  -project Brief.xcodeproj \
  -scheme Brief \
  -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```
