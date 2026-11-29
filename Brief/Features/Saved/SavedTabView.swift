//
//  SavedTabView.swift
//  Brief
//
//  Offline Saved library screen with full-text search, status filters, and storage management.
//

import SwiftUI

struct SavedTabView: View {
    @Environment(AppEnvironment.self) private var environment
    @Bindable var viewModel: SavedTabViewModel
    @State private var isShowingClearConfirmation = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                filterBar

                if !viewModel.allSnapshots.isEmpty {
                    storageSummaryBar
                }

                contentView
            }
            .navigationTitle("Saved")
            .navigationDestination(for: Article.self) { article in
                ArticleReaderView(makeViewModel: environment.makeReaderViewModel(article: article))
            }
            .searchable(
                text: $viewModel.searchText,
                prompt: "Search saved headlines & article text..."
            )
            .toolbar {
                if !viewModel.allSnapshots.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if viewModel.hasRetryableArticles {
                                Button {
                                    Task {
                                        await viewModel.retryAllFailed()
                                    }
                                } label: {
                                    Label("Retry Failed Downloads", systemImage: "arrow.clockwise")
                                }
                            }

                            Button(role: .destructive) {
                                isShowingClearConfirmation = true
                            } label: {
                                Label("Clear Image Cache", systemImage: "photo.badge.minus")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("Offline Storage Actions")
                    }
                }
            }
            .confirmationDialog(
                "Clear Cached Article Images?",
                isPresented: $isShowingClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Clear Images", role: .destructive) {
                    Task {
                        await viewModel.clearCachedImages()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Saved article text and comments remain readable offline. Only downloaded images will be removed.")
            }
            .task {
                await viewModel.loadIfNeeded()
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SavedFilter.allCases) { filter in
                    let isSelected = viewModel.selectedFilter == filter
                    let count = viewModel.count(for: filter)

                    Button {
                        withAnimation(AppMotion.snappy) {
                            viewModel.selectedFilter = filter
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(filter.title)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        isSelected ? Color.white.opacity(0.22) : Color.secondary.opacity(0.18),
                                        in: Capsule()
                                    )
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? .white : .primary)
                        .background(
                            isSelected ? AnyShapeStyle(AppTheme.brandGradient) : AnyShapeStyle(Color.secondary.opacity(0.12)),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(.background)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    private var storageSummaryBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "externaldrive.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("\(viewModel.allSnapshots.count) saved • \(viewModel.formattedStorageUsage) images")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            if viewModel.hasRetryableArticles {
                Button("Retry Failed") {
                    Task {
                        await viewModel.retryAllFailed()
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.brand)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.secondary.opacity(0.06))
    }

    @ViewBuilder
    private var contentView: some View {
        if viewModel.allSnapshots.isEmpty {
            EmptyStateView(
                systemImage: "bookmark",
                title: "No Saved Articles Yet",
                subtitle: "Tap the bookmark icon on any story in Discover to save its readable text, images, and comments offline."
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.filteredSnapshots.isEmpty {
            EmptyStateView(
                systemImage: "line.3.horizontal.decrease.circle",
                title: "No Matching Saved Articles",
                subtitle: "Try a different keyword or reset the status filter.",
                actionTitle: "Reset Filters",
                action: {
                    viewModel.searchText = ""
                    viewModel.selectedFilter = .all
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(viewModel.filteredSnapshots) { snapshot in
                    NavigationLink(value: snapshot.article) {
                        SavedArticleRowView(
                            snapshot: snapshot,
                            thumbnail: viewModel.thumbnail(for: snapshot.heroImageRelativePath),
                            onLoadThumbnail: {
                                await viewModel.loadThumbnailIfNeeded(relativePath: snapshot.heroImageRelativePath)
                            },
                            onRetry: {
                                Task {
                                    await viewModel.retryDownload(storyID: snapshot.id)
                                }
                            },
                            onDelete: {
                                Task {
                                    await viewModel.deleteArticle(storyID: snapshot.id)
                                }
                            }
                        )
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            Task {
                                await viewModel.deleteArticle(storyID: snapshot.id)
                            }
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }
}
