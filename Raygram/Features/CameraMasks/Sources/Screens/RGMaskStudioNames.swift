import Foundation
import RGCore

// The studio's composed labels. The per-item names (filters, parameters, anchors…) are generated
// into RGMaskStudioNamesGenerated.swift.

extension RGMaskStudioNames {
    static func layerTitle(_ effect: RGMaskEffect) -> String {
        if effect.type == .filter, let id = effect.filterId, RGFilterCatalog.descriptor(id) != nil {
            return RGMaskStudioNames.filterTitle(id)
        }
        return RGMaskStudioNames.effectType(effect.type)
    }

    static func layerSubtitle(_ effect: RGMaskEffect) -> String {
        var parts: [String] = []
        if effect.type == .filter, let id = effect.filterId, let descriptor = RGFilterCatalog.descriptor(id) {
            parts.append(RGMaskStudioNames.category(descriptor.category))
            if descriptor.param("anchor") != nil, let anchor = effect.effectiveAnchor {
                parts.append(RGMaskStudioNames.anchor(anchor))
            }
        } else if let anchor = effect.anchor {
            parts.append(RGMaskStudioNames.anchor(anchor))
        }
        if !effect.isEnabled {
            parts.append(RGAppStrings.CameraMasks.Studio.layerOff)
        }
        return parts.joined(separator: " · ")
    }

    static func filterSubtitle(_ descriptor: RGFilterDescriptor) -> String {
        var text = RGAppStrings.CameraMasks.Studio.layerCost(units: "\(descriptor.cost)")
        if descriptor.isHeavy {
            text += " · " + RGAppStrings.CameraMasks.Studio.heavy
        }
        return text + RGMaskStudioNames.needsSuffix(descriptor.needs)
    }

    /// « · needs a face» and the like; empty when the layer needs nothing from Vision.
    static func needsSuffix(_ needs: RGVisionNeeds) -> String {
        if needs.contains(.segmentation) {
            return " · " + RGAppStrings.CameraMasks.Studio.needsSegmentation
        }
        if needs.contains(.landmarks) {
            return " · " + RGAppStrings.CameraMasks.Studio.needsLandmarks
        }
        if needs.contains(.face) {
            return " · " + RGAppStrings.CameraMasks.Studio.needsFace
        }
        return ""
    }

    static func violation(_ violation: RGMaskBudget.Violation) -> String {
        switch violation {
        case let .tooManyEffects(limit):
            return RGAppStrings.CameraMasks.Studio.Violation.tooManyEffects(count: limit)
        case .tooManyHeavy:
            return RGAppStrings.CameraMasks.Studio.Violation.tooManyHeavy
        case .tooManySegmentation:
            return RGAppStrings.CameraMasks.Studio.Violation.tooManySegmentation
        case .tooManyFaceWarps:
            return RGAppStrings.CameraMasks.Studio.Violation.tooManyFaceWarps
        case .tooManyAnimated:
            return RGAppStrings.CameraMasks.Studio.Violation.tooManyAnimated
        case .overBudget:
            return RGAppStrings.CameraMasks.Studio.Violation.overBudget
        }
    }
}
