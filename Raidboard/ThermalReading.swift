// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct ThermalReading: Equatable, Sendable, Identifiable {
    enum Kind: CaseIterable, Sendable { case cpu, gpu, board, other }
    var id: Kind { kind }
    let kind: Kind
    let name: String
    let celsius: Double
    let severity: Int

    init?(_ sensor: Sensors.Metrics.Temperature.Sensor) {
        let channel = sensor.id?.components(separatedBy: ":").last ?? ""
        if channel.hasSuffix("_input") && !channel.hasPrefix("temp") { return nil }
        let label = (sensor.name ?? "").lowercased()
        func chip(_ prefixes: String...) -> Bool { prefixes.contains(where: label.hasPrefix) }
        let type = sensor.type
        if ["DISK", "NVME"].contains(type) || chip("nvme", "drivetemp") { return nil }
        if type == "GPU" || chip("amdgpu","radeon","nouveau","i915","xe-") { kind = .gpu }
        else if ["CPU_PACKAGE","CPU_CORE"].contains(type) || chip("k10temp","zenpower","coretemp") || label.contains("cpu") { kind = .cpu }
        else if ["MOTHERBOARD","CHIPSET","VRM","AMBIENT"].contains(type) || chip("it8","nct","w83","f71","acpitz","asus") { kind = .board }
        else { kind = .other }
        name = sensor.name ?? ""
        severity = sensor.current.status == "CRITICAL" ? 2 : (sensor.current.status == "WARNING" ? 1 : 0)
        let t = sensor.current.value
        switch sensor.current.unit {
        case "CELSIUS": celsius = t
        case "FAHRENHEIT": celsius = (t - 32) / 1.8
        case "KELVIN": celsius = t - 273.15
        case "RANKINE": celsius = t / 1.8 - 273.15
        default: return nil
        }
        guard celsius > 0 && celsius < 120 else { return nil }
    }
}

extension Sensors {
    var summary: [ThermalReading] {
        let readings = metrics.temperature?.sensors.compactMap(ThermalReading.init) ?? []
        var result = [ThermalReading]()
        for kind in ThermalReading.Kind.allCases {
            let item = readings.filter { $0.kind == kind }.max {
                ($0.severity, $0.celsius) < ($1.severity, $1.celsius)
            }
            if let item, kind != .other || result.isEmpty || item.severity > 0 { result.append(item) }
        }
        return result
    }
}
