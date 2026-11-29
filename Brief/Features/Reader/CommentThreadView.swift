//
//  CommentThreadView.swift
//  Brief
//
//  Collapsible nested Hacker News discussion view with depth-capped indentation.
//

import SwiftUI

struct CommentThreadView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let comments: [ArticleComment]
    let storyAuthor: String
    let fontSize: ReaderFontSize

    @State private var collapsedCommentIDs: Set<Int> = []

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    private var maxVisualDepth: Int {
        horizontalSizeClass == .regular ? 12 : 8
    }

    private var visibleComments: [ArticleComment] {
        var output: [ArticleComment] = []
        var collapsedUntilDepth: Int?

        for comment in comments {
            if let limitDepth = collapsedUntilDepth {
                if comment.depth > limitDepth {
                    continue
                }
                collapsedUntilDepth = nil
            }

            output.append(comment)

            if collapsedCommentIDs.contains(comment.id) {
                collapsedUntilDepth = comment.depth
            }
        }
        return output
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(visibleComments) { comment in
                commentRow(comment)
                Divider()
                    .padding(.leading, indentationPadding(for: comment.depth))
            }
        }
    }

    private func commentRow(_ comment: ArticleComment) -> some View {
        let isCollapsed = collapsedCommentIDs.contains(comment.id)
        let indent = indentationPadding(for: comment.depth)

        return HStack(alignment: .top, spacing: 10) {
            if comment.depth > 0 {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(depthAccentColor(for: comment.depth))
                    .frame(width: 2.5)
                    .padding(.vertical, 2)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(comment.author)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(
                            comment.isDeleted
                                ? Color.secondary
                                : (comment.author == storyAuthor ? AppTheme.brand : Color.primary)
                        )

                    if comment.author == storyAuthor && !comment.isDeleted {
                        Text("OP")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(AppTheme.brand)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(AppTheme.brand.opacity(0.14), in: Capsule())
                    }

                    Text(Self.relativeFormatter.localizedString(for: comment.createdAt, relativeTo: .now))
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    if comment.childCount > 0 || !comment.isDeleted {
                        Button {
                            withAnimation(AppMotion.quick) {
                                toggleCollapse(commentID: comment.id)
                            }
                        } label: {
                            Image(systemName: isCollapsed ? "plus.square" : "minus.square")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(isCollapsed ? "Expand comment thread" : "Collapse comment thread")
                        .accessibilityValue(isCollapsed ? "Collapsed" : "Expanded")
                        .accessibilityHint("Double tap to toggle replies")
                    }
                }

                if isCollapsed {
                    Text("Thread collapsed (\(comment.childCount) replies)")
                        .font(.caption)
                        .italic()
                        .foregroundStyle(.secondary)
                } else {
                    Text(comment.plainText)
                        .font(.system(size: max(14, fontSize.bodyPointSize - 1)))
                        .foregroundStyle(comment.isDeleted ? .secondary : .primary)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.leading, indent)
    }

    private func toggleCollapse(commentID: Int) {
        if collapsedCommentIDs.contains(commentID) {
            collapsedCommentIDs.remove(commentID)
        } else {
            collapsedCommentIDs.insert(commentID)
        }
    }

    private func indentationPadding(for depth: Int) -> CGFloat {
        let clampedDepth = min(max(0, depth), maxVisualDepth)
        return CGFloat(clampedDepth) * 12
    }

    private func depthAccentColor(for depth: Int) -> Color {
        let palette: [Color] = [
            AppTheme.brand.opacity(0.65),
            Color.blue.opacity(0.55),
            Color.teal.opacity(0.55),
            Color.purple.opacity(0.55),
            Color.orange.opacity(0.55)
        ]
        return palette[(max(0, depth - 1)) % palette.count]
    }
}
