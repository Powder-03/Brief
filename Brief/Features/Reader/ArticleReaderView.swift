//
//  ArticleReaderView.swift
//  Brief
//
//  Offline-capable article reader and HN comment viewer with typography controls
//  and online Safari fallback.
//

import SwiftUI

struct ArticleReaderView: View {
    @State private var viewModel: ArticleReaderViewModel
    @State private var presentedWebURL: IdentifiableWebURL?

    private static let cachedDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    init(makeViewModel: @autoclosure @escaping () -> ArticleReaderViewModel) {
        _viewModel = State(initialValue: makeViewModel())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection

                Picker("View", selection: $viewModel.selectedReaderTab) {
                    Text("Article").tag(ArticleReaderViewModel.ReaderTab.article)
                    Text("Comments (\(viewModel.article.commentCount))")
                        .tag(ArticleReaderViewModel.ReaderTab.comments)
                }
                .pickerStyle(.segmented)

                switch viewModel.selectedReaderTab {
                case .article:
                    articleContentSection
                case .comments:
                    commentsSection
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: AppTheme.readerMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task {
                        await viewModel.toggleBookmark()
                    }
                } label: {
                    Image(systemName: viewModel.article.isSaved ? "bookmark.fill" : "bookmark")
                        .foregroundStyle(viewModel.article.isSaved ? AppTheme.brand : .primary)
                }
                .accessibilityLabel(viewModel.article.isSaved ? "Remove Bookmark" : "Save Offline")

                Menu {
                    Picker("Text Size", selection: $viewModel.readerFontSize) {
                        ForEach(ReaderFontSize.allCases) { size in
                            Text(size.title).tag(size)
                        }
                    }
                } label: {
                    Image(systemName: "textformat.size")
                }
                .accessibilityLabel("Reader Text Size")

                ShareLink(item: viewModel.article.shareURL) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share article")

                Button {
                    if let url = viewModel.article.url, viewModel.canOpenOriginalOnline {
                        presentedWebURL = IdentifiableWebURL(url: url)
                    }
                } label: {
                    Image(systemName: "safari")
                }
                .disabled(!viewModel.canOpenOriginalOnline)
                .accessibilityLabel(
                    viewModel.canOpenOriginalOnline
                        ? "Open Original Webpage"
                        : "Open Original Webpage, requires internet"
                )
            }
        }
        .sheet(item: $presentedWebURL) { target in
            SafariWebView(url: target.url)
                .ignoresSafeArea()
        }
        .task {
            await viewModel.loadIfNeeded()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(viewModel.article.domainLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(viewModel.article.kind == .selfPost ? AppTheme.brand : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (viewModel.article.kind == .selfPost ? AppTheme.brand.opacity(0.12) : Color.secondary.opacity(0.12)),
                        in: Capsule()
                    )

                Spacer(minLength: 4)

                if viewModel.article.isSaved {
                    OfflineStatusBadge(status: viewModel.article.offlineStatus)
                }
            }

            Text(viewModel.article.title)
                .font(.system(size: viewModel.readerFontSize.titlePointSize, weight: .bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            HStack(spacing: 12) {
                Label("\(viewModel.article.points)", systemImage: "arrow.up")
                Text("by \(viewModel.article.author)")
                if case .loaded(let content) = viewModel.contentState {
                    Text("• \(content.estimatedReadingMinutes) min read")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var articleContentSection: some View {
        switch viewModel.contentState {
        case .loading:
            VStack(spacing: 12) {
                ProgressView()
                Text("Extracting readable article...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 220)

        case .loaded(let content):
            OfflineContentBlocksView(
                content: content,
                fontSize: viewModel.readerFontSize,
                isOnline: viewModel.isOnline,
                localImage: { viewModel.localImage(for: $0) },
                onLoadLocalImage: { await viewModel.loadLocalImageIfNeeded(relativePath: $0) }
            )

        case .partial(let content, let note):
            VStack(alignment: .leading, spacing: 14) {
                partialNoticeCard(message: note)

                if let content {
                    OfflineContentBlocksView(
                        content: content,
                        fontSize: viewModel.readerFontSize,
                        isOnline: viewModel.isOnline,
                        localImage: { viewModel.localImage(for: $0) },
                        onLoadLocalImage: { await viewModel.loadLocalImageIfNeeded(relativePath: $0) }
                    )
                }
            }

        case .queuedOffline:
            EmptyStateView(
                systemImage: "clock.arrow.circlepath",
                title: "Queued for Offline Download",
                subtitle: "This article is saved in your library and will download automatically when you reconnect."
            )
            .padding(.top, 24)

        case .downloading:
            VStack(spacing: 12) {
                ProgressView()
                Text("Saving article and images for offline reading...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 220)

        case .failed(let message):
            VStack(spacing: 16) {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "Couldn't Extract Article",
                    subtitle: message,
                    actionTitle: viewModel.isOnline ? "Retry" : nil,
                    action: viewModel.isOnline ? {
                        Task {
                            await viewModel.retryOfflineDownload()
                        }
                    } : nil
                )

                if viewModel.canOpenOriginalOnline, let url = viewModel.article.url {
                    Button("Open Original in Safari") {
                        presentedWebURL = IdentifiableWebURL(url: url)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.brand)
                }
            }
            .padding(.top, 16)

        case .unavailableOffline:
            EmptyStateView(
                systemImage: "wifi.slash",
                title: "Article Not Saved for Offline Reading",
                subtitle: "Save this story now to queue it for automatic download when you're back online.",
                actionTitle: viewModel.article.isSaved ? nil : "Save for Later",
                action: viewModel.article.isSaved ? nil : {
                    Task {
                        await viewModel.toggleBookmark()
                    }
                }
            )
            .padding(.top, 24)
        }
    }

    @ViewBuilder
    private var commentsSection: some View {
        switch viewModel.commentsState {
        case .loading:
            VStack(spacing: 12) {
                ProgressView()
                Text("Loading comments...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 220)

        case .loaded(let comments, let isFromCache, let cachedAt):
            VStack(alignment: .leading, spacing: 12) {
                if isFromCache {
                    HStack(spacing: 6) {
                        Image(systemName: "internaldrive")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let cachedAt {
                            Text("Cached comments • \(Self.cachedDateFormatter.localizedString(for: cachedAt, relativeTo: .now))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Showing cached comments")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                CommentThreadView(
                    comments: comments,
                    storyAuthor: viewModel.article.author,
                    fontSize: viewModel.readerFontSize
                )
            }

        case .empty(let isOffline):
            EmptyStateView(
                systemImage: isOffline ? "bubble.left.and.exclamationmark.bubble.right" : "bubble.left",
                title: isOffline ? "Comments Unavailable Offline" : "No Comments Yet",
                subtitle: isOffline
                    ? "Save this article while online to cache its Hacker News discussion thread."
                    : "Be the first to join the discussion on Hacker News."
            )
            .padding(.top, 24)

        case .failed(let message):
            EmptyStateView(
                systemImage: "wifi.exclamationmark",
                title: "Couldn't Load Comments",
                subtitle: message,
                actionTitle: viewModel.isOnline ? "Retry" : nil,
                action: viewModel.isOnline ? {
                    Task {
                        await viewModel.reload()
                    }
                } : nil
            )
            .padding(.top, 24)
        }
    }

    private func partialNoticeCard(message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(AppTheme.partialOffline)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.primary)
            }

            HStack(spacing: 16) {
                if viewModel.isOnline {
                    Button("Retry Download") {
                        Task {
                            await viewModel.retryOfflineDownload()
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.brand)
                }

                if viewModel.canOpenOriginalOnline, let url = viewModel.article.url {
                    Button("Open Original") {
                        presentedWebURL = IdentifiableWebURL(url: url)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.brand)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.partialOffline.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct IdentifiableWebURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
