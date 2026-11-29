//
//  ArticleRowView.swift
//  Brief
//
//  Scannable feed row presenting story headline, source badge, metrics, and bookmark toggle.
//

import SwiftUI

struct ArticleRowView: View {
    let article: Article
    let onToggleBookmark: () -> Void

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(article.domainLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(article.kind == .selfPost ? AppTheme.brand : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (article.kind == .selfPost ? AppTheme.brand.opacity(0.12) : Color.secondary.opacity(0.12)),
                            in: Capsule()
                        )

                    Text(relativeTimeString)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    if article.isSaved {
                        OfflineStatusBadge(status: article.offlineStatus)
                    }
                }

                Text(article.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 14) {
                    Label("\(article.points)", systemImage: "arrow.up")
                    Label("\(article.commentCount)", systemImage: "bubble.right")
                    Text(article.author)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(CompactMetricLabelStyle())
            }

            Button(action: onToggleBookmark) {
                Image(systemName: article.isSaved ? "bookmark.fill" : "bookmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(article.isSaved ? AppTheme.brand : .secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(article.isSaved ? "Remove Bookmark" : "Save Offline")
            .accessibilityHint(
                article.isSaved
                    ? "Removes this story from your offline library"
                    : "Downloads this story for offline reading"
            )
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAction(
            named: article.isSaved ? "Remove Bookmark" : "Save Offline",
            onToggleBookmark
        )
    }

    private var relativeTimeString: String {
        Self.relativeFormatter.localizedString(for: article.createdAt, relativeTo: .now)
    }

    private var accessibilitySummary: String {
        var summary = "\(article.title), \(article.domainLabel), \(article.points) points, \(article.commentCount) comments, by \(article.author), \(relativeTimeString)"
        if article.isSaved {
            summary += ", \(article.offlineStatus.accessibilityDescription)"
        }
        return summary
    }
}

private struct CompactMetricLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}
