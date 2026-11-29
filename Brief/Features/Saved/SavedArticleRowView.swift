//
//  SavedArticleRowView.swift
//  Brief
//
//  Saved library row displaying cached thumbnail, reading estimate, size, and retry controls.
//

import SwiftUI
import UIKit

struct SavedArticleRowView: View {
    let snapshot: SavedArticleSnapshot
    let thumbnail: UIImage?
    let onLoadThumbnail: () async -> Void
    let onRetry: () -> Void
    let onDelete: () -> Void

    @ScaledMetric(relativeTo: .body) private var thumbnailSize: CGFloat = 68

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB]
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let relativePath = snapshot.heroImageRelativePath {
                thumbnailView(for: relativePath)
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(snapshot.article.domainLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(snapshot.article.kind == .selfPost ? AppTheme.brand : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (snapshot.article.kind == .selfPost ? AppTheme.brand.opacity(0.12) : Color.secondary.opacity(0.12)),
                            in: Capsule()
                        )

                    Spacer(minLength: 4)

                    OfflineStatusBadge(status: snapshot.article.offlineStatus)
                }

                Text(snapshot.article.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let errorMessage = snapshot.lastErrorMessage,
                   snapshot.article.offlineStatus == .failed || snapshot.article.offlineStatus == .partial {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(AppTheme.statusColor(for: snapshot.article.offlineStatus))
                        .lineLimit(2)
                } else if !snapshot.excerpt.isEmpty && snapshot.excerpt != snapshot.article.title {
                    Text(snapshot.excerpt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 12) {
                    Text("\(snapshot.estimatedReadingMinutes) min read")
                    if snapshot.byteSize > 0 {
                        Text(Self.byteFormatter.string(fromByteCount: snapshot.byteSize))
                    }
                    Text("Saved \(Self.relativeFormatter.localizedString(for: snapshot.savedAt, relativeTo: .now))")
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if snapshot.article.offlineStatus == .failed || snapshot.article.offlineStatus == .partial {
                        Button("Retry", action: onRetry)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(AppTheme.brand)
                            .buttonStyle(.borderless)
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityLabel("Retry offline download")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAction(named: "Remove Saved Article", onDelete)
        .accessibilityActions {
            if snapshot.article.offlineStatus == .failed || snapshot.article.offlineStatus == .partial {
                Button("Retry Download", action: onRetry)
            }
        }
    }

    @ViewBuilder
    private func thumbnailView(for relativePath: String) -> some View {
        Group {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color.secondary.opacity(0.12)
                    Image(systemName: "photo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: thumbnailSize, height: thumbnailSize)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
        .task(id: relativePath) {
            await onLoadThumbnail()
        }
    }

    private var accessibilitySummary: String {
        "\(snapshot.article.title), \(snapshot.article.domainLabel), \(snapshot.article.offlineStatus.accessibilityDescription), \(snapshot.estimatedReadingMinutes) minute read"
    }
}
