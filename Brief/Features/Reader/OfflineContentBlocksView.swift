//
//  OfflineContentBlocksView.swift
//  Brief
//
//  Renders extracted article blocks and hero imagery cleanly in offline or online modes.
//

import SwiftUI
import UIKit

struct OfflineContentBlocksView: View {
    @ScaledMetric(relativeTo: .body) private var dynamicTypeBaseline: CGFloat = 17

    let content: OfflineArticleContent
    let fontSize: ReaderFontSize
    let isOnline: Bool
    let localImage: (String) -> UIImage?
    let onLoadLocalImage: (String) async -> Void

    private var scaledBodySize: Double {
        fontSize.bodyPointSize * (Double(dynamicTypeBaseline) / 17.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heroImageSection

            if content.blocks.isEmpty {
                Text("No readable paragraphs were found in this page.")
                    .font(.system(size: scaledBodySize))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(content.blocks) { block in
                    blockView(for: block)
                }
            }
        }
    }

    @ViewBuilder
    private var heroImageSection: some View {
        if let relativePath = content.heroImageRelativePath {
            localCachedImageView(
                relativePath: relativePath,
                caption: nil
            )
        } else if isOnline, let remoteURL = content.heroImageRemoteURL {
            onlineRemoteImageView(url: remoteURL, caption: nil)
        }
    }

    @ViewBuilder
    private func blockView(for block: ContentBlock) -> some View {
        switch block {
        case .heading(_, let level, let text):
            Text(text)
                .font(.system(size: headingSize(for: level), weight: .bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .textSelection(.enabled)

        case .paragraph(_, let text):
            Text(text)
                .font(.system(size: scaledBodySize))
                .foregroundStyle(.primary)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .blockquote(_, let text):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(AppTheme.brand)
                    .frame(width: 3)

                Text(text)
                    .font(.system(size: max(14, scaledBodySize - 1)))
                    .italic()
                    .foregroundStyle(.secondary)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 4)

        case .codeBlock(_, let text):
            ScrollView(.horizontal, showsIndicators: true) {
                Text(text)
                    .font(.system(size: max(13, scaledBodySize - 2), design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .padding(12)
            }
            .background(.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.secondary.opacity(0.18), lineWidth: 1)
            )

        case .listItem(_, let ordered, let index, let text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(ordered ? "\(index)." : "•")
                    .font(.system(size: scaledBodySize, weight: .semibold))
                    .foregroundStyle(AppTheme.brand)
                    .frame(minWidth: 18, alignment: .trailing)

                Text(text)
                    .font(.system(size: scaledBodySize))
                    .foregroundStyle(.primary)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

        case .image(_, _, let remoteURL, let relativeLocalPath, let caption):
            if let relativeLocalPath {
                localCachedImageView(relativePath: relativeLocalPath, caption: caption)
            } else if isOnline {
                onlineRemoteImageView(url: remoteURL, caption: caption)
            } else {
                offlineUnavailableImagePlaceholder(caption: caption)
            }
        }
    }

    private func localCachedImageView(relativePath: String, caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let uiImage = localImage(relativePath) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(.secondary.opacity(0.10))
                    .frame(height: 180)
                    .overlay {
                        ProgressView()
                    }
                    .task(id: relativePath) {
                        await onLoadLocalImage(relativePath)
                    }
            }

            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func onlineRemoteImageView(url: URL, caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                case .failure:
                    offlineUnavailableImagePlaceholder(caption: nil, message: "Image failed to load")
                case .empty:
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.secondary.opacity(0.10))
                        .frame(height: 180)
                        .overlay {
                            ProgressView()
                        }
                @unknown default:
                    EmptyView()
                }
            }

            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func offlineUnavailableImagePlaceholder(
        caption: String?,
        message: String = "Image not cached offline"
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))

            if let caption, !caption.isEmpty {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func headingSize(for level: Int) -> Double {
        let offset: Double
        switch level {
        case 1:
            offset = 6
        case 2:
            offset = 4
        case 3:
            offset = 2
        default:
            offset = 1
        }
        return scaledBodySize + offset
    }
}
