import SwiftUI

/// A long catalog screen, kept over 400 lines on purpose: stoke's tests edit a body in a large view file.
/// Open it with the launch argument `-screen catalog`.
struct CatalogView: View {
    @State private var query = ""
    @State private var showsOnlyFavorites = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                searchField
                categoryChips
                stringsSection
                keysSection
                windsSection
                brassSection
                percussionSection
                voicesSection
                electronicSection
                folkSection
                footer
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    private var header: some View {
        Rectangle()
            .fill(Color(red: 0.55, green: 0.24, blue: 0.70))
            .frame(height: 260)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Catalog")
                        .font(.largeTitle.bold())
                    Text("Every instrument in one place")
                        .font(.subheadline)
                }
                .foregroundStyle(.white)
                .padding(24)
            }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search instruments", text: $query)
                .textFieldStyle(.plain)
            Toggle("Favorites", isOn: $showsOnlyFavorites)
                .labelsHidden()
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .padding(16)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Strings")
                chip("Keys")
                chip("Winds")
                chip("Brass")
                chip("Percussion")
                chip("Voices")
                chip("Electronic")
                chip("Folk")
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
    }

    private func chip(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private var stringsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Strings")
            row(
                "Violin",
                detail: "Strings · item 1",
                isFavorite: true
            )
            row(
                "Viola",
                detail: "Strings · item 2",
                isFavorite: false
            )
            row(
                "Cello",
                detail: "Strings · item 3",
                isFavorite: false
            )
            row(
                "Double bass",
                detail: "Strings · item 4",
                isFavorite: true
            )
            row(
                "Harp",
                detail: "Strings · item 5",
                isFavorite: false
            )
            row(
                "Guitar",
                detail: "Strings · item 6",
                isFavorite: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var keysSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Keys")
            row(
                "Grand piano",
                detail: "Keys · item 1",
                isFavorite: true
            )
            row(
                "Upright piano",
                detail: "Keys · item 2",
                isFavorite: false
            )
            row(
                "Organ",
                detail: "Keys · item 3",
                isFavorite: false
            )
            row(
                "Harpsichord",
                detail: "Keys · item 4",
                isFavorite: true
            )
            row(
                "Celesta",
                detail: "Keys · item 5",
                isFavorite: false
            )
            row(
                "Accordion",
                detail: "Keys · item 6",
                isFavorite: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var windsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Winds")
            row(
                "Flute",
                detail: "Winds · item 1",
                isFavorite: true
            )
            row(
                "Oboe",
                detail: "Winds · item 2",
                isFavorite: false
            )
            row(
                "Clarinet",
                detail: "Winds · item 3",
                isFavorite: false
            )
            row(
                "Bassoon",
                detail: "Winds · item 4",
                isFavorite: true
            )
            row(
                "Saxophone",
                detail: "Winds · item 5",
                isFavorite: false
            )
            row(
                "Recorder",
                detail: "Winds · item 6",
                isFavorite: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var brassSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Brass")
            row(
                "Trumpet",
                detail: "Brass · item 1",
                isFavorite: true
            )
            row(
                "Horn",
                detail: "Brass · item 2",
                isFavorite: false
            )
            row(
                "Trombone",
                detail: "Brass · item 3",
                isFavorite: false
            )
            row(
                "Tuba",
                detail: "Brass · item 4",
                isFavorite: true
            )
            row(
                "Cornet",
                detail: "Brass · item 5",
                isFavorite: false
            )
            row(
                "Flugelhorn",
                detail: "Brass · item 6",
                isFavorite: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var percussionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Percussion")
            row(
                "Timpani",
                detail: "Percussion · item 1",
                isFavorite: true
            )
            row(
                "Snare drum",
                detail: "Percussion · item 2",
                isFavorite: false
            )
            row(
                "Bass drum",
                detail: "Percussion · item 3",
                isFavorite: false
            )
            row(
                "Cymbals",
                detail: "Percussion · item 4",
                isFavorite: true
            )
            row(
                "Marimba",
                detail: "Percussion · item 5",
                isFavorite: false
            )
            row(
                "Glockenspiel",
                detail: "Percussion · item 6",
                isFavorite: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var voicesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Voices")
            row(
                "Soprano",
                detail: "Voices · item 1",
                isFavorite: true
            )
            row(
                "Alto",
                detail: "Voices · item 2",
                isFavorite: false
            )
            row(
                "Tenor",
                detail: "Voices · item 3",
                isFavorite: false
            )
            row(
                "Baritone",
                detail: "Voices · item 4",
                isFavorite: true
            )
            row(
                "Bass",
                detail: "Voices · item 5",
                isFavorite: false
            )
            row(
                "Choir",
                detail: "Voices · item 6",
                isFavorite: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var electronicSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Electronic")
            row(
                "Synthesizer",
                detail: "Electronic · item 1",
                isFavorite: true
            )
            row(
                "Drum machine",
                detail: "Electronic · item 2",
                isFavorite: false
            )
            row(
                "Sampler",
                detail: "Electronic · item 3",
                isFavorite: false
            )
            row(
                "Theremin",
                detail: "Electronic · item 4",
                isFavorite: true
            )
            row(
                "Vocoder",
                detail: "Electronic · item 5",
                isFavorite: false
            )
            row(
                "Looper",
                detail: "Electronic · item 6",
                isFavorite: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var folkSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Folk")
            row(
                "Banjo",
                detail: "Folk · item 1",
                isFavorite: true
            )
            row(
                "Mandolin",
                detail: "Folk · item 2",
                isFavorite: false
            )
            row(
                "Fiddle",
                detail: "Folk · item 3",
                isFavorite: false
            )
            row(
                "Tin whistle",
                detail: "Folk · item 4",
                isFavorite: true
            )
            row(
                "Bagpipes",
                detail: "Folk · item 5",
                isFavorite: false
            )
            row(
                "Dulcimer",
                detail: "Folk · item 6",
                isFavorite: false
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .padding(.top, 8)
    }

    private func row(_ name: String, detail: String, isFavorite: Bool) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.systemGray5))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "music.note")
                        .foregroundStyle(.secondary)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.body)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isFavorite {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
            }
        }
        .padding(.vertical, 4)
        .opacity(matches(name) ? 1 : 0.35)
    }

    private func matches(_ name: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("Prices and availability change daily.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("Questions? Ask in the shop.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .padding(.bottom, 40)
    }
}
