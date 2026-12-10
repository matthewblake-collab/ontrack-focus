//
//  OnTrackWidgetBundle.swift
//  OnTrackWidget
//
//  Created by Matthew blake on 13/5/2026.
//

import WidgetKit
import SwiftUI

@main
struct OnTrackWidgetBundle: WidgetBundle {
    var body: some Widget {
        ReadinessHomeWidget()
        ReadinessLockWidget()
        HeartRateLiveActivityWidget()
    }
}
