---
id: card
kind: project
title: "Check-in Apple"
projects: [checkin-apple]
tags: [checkin, swift, macos, ios, watchos, widgetkit]
status: active
summary: "Native SwiftUI Apple clients (macOS, iOS, WidgetKit, Watch) for Check-in built with XcodeGen and SwiftPM."
watched_paths:
  checkin-apple:
    - Package.swift
    - project.yml
---

- Targets: `CheckInMac`, `CheckInMobile`, `OverviewMac`, `OverviewMobile`, `TripWatch` defined in `project.yml`.
- Backend contract: connects to Check-in API (`car`); see `kb://contracts/checkin-identity-and-data-access` and `kb://contracts/checkin-mcp-and-automations`.
