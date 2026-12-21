# Check-in 1.0 preview

This preview runs on Apple silicon Macs with macOS 15 or newer. The ad hoc ZIP is sandboxed and offline. It has no network entitlement, CloudKit, widget extension, automatic updater, Developer ID signature or Apple notarization. macOS may prevent it from opening. The source build instructions are in the README.

## Before opening an existing garage

Use the previous app to make an encrypted backup. Keep its recovery key separately. The preview opens the existing store on the same Mac. Older builds do not understand new service deadlines and car effects, so avoid switching back and forth.

## Try it

- Drop a vehicle photo on the garage, check the locally generated cutout and tap up to two points to position the lights.
- Open the menu bar car and enter a Russian expense description, or drop a receipt into the inspector. Check the suggested fields before saving. Use Command-Z and Shift-Command-Z to undo and redo.
- In Service, schedule a date or mileage, log a part change or tires, track documents and opt in to local notifications.
- In Analytics, compare periods, estimate trip and depreciation costs and share a yearly recap. Forecasts need enough history.

## Provisioned builds

The Xcode targets also include an iPhone and iPad app, receipt scanning, private iCloud sync and small and medium widgets. Widget summaries are opt-in and disabled by the app lock. Provisioning, production CloudKit deployment and real-device checks are required before distribution.
