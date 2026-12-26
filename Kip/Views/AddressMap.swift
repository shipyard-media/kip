import CoreLocation
import KipKit
import MapKit
import SwiftUI

/// A small Apple map under a reply that has an address in it (kip#199), with a pin on each one.
/// A tap opens Maps, ready for directions. Until every address is looked up, and when none can
/// be placed for sure or there's no internet, there's nothing here and the words stay as they are.
struct AddressMap: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.shortPane) private var shortPane
    /// What shows of the reply, as Kip wrote it.
    let text: String

    @State private var places: [AddressPlace] = []

    var body: some View {
        VStack(spacing: 0) {
            if places.isEmpty {
                // An empty view never appears, so its task would never run.
                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            } else {
                map
                    .padding(.bottom, 10)
            }
        }
        // Tries again once the Mac is back, which is when the internet usually is too.
        .task(id: "\(store.isConnected)|\(text)") {
            let text = self.text
            let found = await Task.detached(priority: .utility) { Addresses.find(in: text) }.value
            let placed = await AddressPlaces.places(for: found)
            guard !Task.isCancelled, placed.map(\.id) != places.map(\.id) else { return }
            places = placed
        }
    }

    private var map: some View {
        Button(action: open) {
            Map(initialPosition: position, interactionModes: []) {
                ForEach(places) { place in
                    Marker(place.address.street, coordinate: place.coordinate)
                }
            }
            .mapControlVisibility(.hidden)
            // A picture to tap: scrolling over it moves the conversation, not the map.
            .allowsHitTesting(false)
            .frame(height: shortPane ? 120 : 160)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
                .allowsHitTesting(false)
        }
        .frame(maxWidth: 400)
        // Other places are another map: a map only looks at its starting position once.
        .id(places.map(\.id))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHint(Text("Opens Maps."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        #if os(macOS)
        .help("Open in Maps")
        #endif
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The streets around one place, or as much as it takes to show them all.
    private var position: MapCameraPosition {
        guard places.count == 1 else { return .automatic }
        return .region(MKCoordinateRegion(center: places[0].coordinate, latitudinalMeters: 600, longitudinalMeters: 600))
    }

    private var label: Text {
        Text("Map of \(places.map(\.address.line).formatted(.list(type: .and)))")
    }

    private func open() {
        MKMapItem.openMaps(with: places.map { MKMapItem(placemark: MKPlacemark(placemark: $0.placemark)) }, launchOptions: nil)
    }
}

/// An address with its place on the map.
struct AddressPlace: Identifiable {
    let address: StreetAddress
    let placemark: CLPlacemark
    let coordinate: CLLocationCoordinate2D

    var id: StreetAddress { address }
}

/// Looks addresses up with Apple's map service, one at a time, and remembers the answers until
/// Kip quits, so going back to a conversation asks nothing again. Only the address is sent.
@MainActor
private enum AddressPlaces {
    /// nil inside for one that can't be placed for sure.
    private static var known: [StreetAddress: AddressPlace?] = [:]

    static func places(for addresses: [StreetAddress]) async -> [AddressPlace] {
        var places: [AddressPlace] = []
        for address in addresses {
            guard !Task.isCancelled else { return [] }
            if let place = await lookUp(address) { places.append(place) }
        }
        return places
    }

    private static func lookUp(_ address: StreetAddress) async -> AddressPlace? {
        if let answer = known[address] { return answer }
        let geocoder = CLGeocoder()
        do {
            let marks = try await geocoder.geocodeAddressString(address.line)
            let found = marks.map {
                FoundAddress(number: $0.subThoroughfare, street: $0.thoroughfare, city: $0.locality, area: $0.subLocality,
                             state: $0.administrativeArea, zip: $0.postalCode)
            }
            var place: AddressPlace?
            if let index = FoundAddress.pick(for: address, from: found), let location = marks[index].location {
                place = AddressPlace(address: address, placemark: marks[index], coordinate: location.coordinate)
            }
            known.updateValue(place, forKey: address)
            return place
        } catch let error as CLError where error.code == .geocodeFoundNoResult || error.code == .geocodeFoundPartialResult {
            known.updateValue(nil, forKey: address)
            return nil
        } catch {
            // No internet, or too many at once: asked again the next time it shows.
            return nil
        }
    }
}
