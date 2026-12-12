//
//  TripMapSheet.swift
//  ID3Maps host app.
//
//  Tapping a trip card shows its route. Trips come from the Worker (no positions); the routes
//  live in the Kørebog on the phone, so the drives recorded in the same time span are drawn
//  (a trip joined across a short stop can be several drives).
//

import SwiftUI
import MapKit

struct TripMapSheet: View {
    let trip: Trip
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [[CLLocationCoordinate2D]] = []
    @State private var loaded = false

    /// Kørebog drives in the ID.3 that overlap the trip (+-5 min).
    private var drives: [DriveLogEntry] {
        let lo = trip.startDate.addingTimeInterval(-5 * 60), hi = trip.endDate.addingTimeInterval(5 * 60)
        return DriveLog.shared.entries
            .filter { !$0.manual && $0.otherCar != true && $0.end >= lo && $0.start <= hi }
            .sorted { $0.start < $1.start }
    }

    var body: some View {
        NavigationStack {
            Group {
                if loaded && lines.isEmpty {
                    ContentUnavailableView("Ingen rute", systemImage: "map",
                                           description: Text("Turen findes ikke i Kørebogen."))
                } else {
                    map
                }
            }
            .navigationTitle("\(DK.time(trip.startDate))–\(DK.time(trip.endDate)) · \(DK.num(trip.km, 0)) km")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } }
            }
        }
        .task {
            var out: [[CLLocationCoordinate2D]] = []
            for e in drives {
                var pts = RouteStore.load(e.id)
                if pts.count < 2 { pts = RouteStore.load(e.id, estimate: true) }
                if pts.count < 2 { pts = await RouteEstimator.route(for: e) ?? [] }
                if pts.count >= 2 { out.append(pts.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }) }
            }
            lines = out
            loaded = true
        }
    }

    private var map: some View {
        let ds = drives
        return Map(initialPosition: .automatic) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, c in
                MapPolyline(coordinates: c).stroke(.blue, lineWidth: 4)
            }
            if let a = ds.first?.from {
                Marker(ds.first?.fromText.isEmpty == false ? ds.first!.fromText : "Start", systemImage: "flag.fill",
                       coordinate: CLLocationCoordinate2D(latitude: a.lat, longitude: a.lon)).tint(.green)
            }
            if let b = ds.last?.to {
                Marker(ds.last?.toText.isEmpty == false ? ds.last!.toText : "Mål", systemImage: "flag.checkered",
                       coordinate: CLLocationCoordinate2D(latitude: b.lat, longitude: b.lon)).tint(.red)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .id(lines.count)
        .ignoresSafeArea(edges: .bottom)
    }
}
