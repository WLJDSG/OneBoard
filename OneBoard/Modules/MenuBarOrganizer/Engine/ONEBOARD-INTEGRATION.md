# OneBoard embedding

Imported from Thaw 2.0.1, commit `d5eab80b4e1f62328a8b130994220e49524a48d1`, under GPL-3.0. Original file headers, resources and tests are retained.

`Thaw.xcodeproj` builds its main target as `Thaw.bundle` (module `Thaw`) and the upstream `MenuBarItemService.xpc`. `OneBoardThawRuntime` is the bundle's Objective-C principal class. It accepts OneBoard's main status item and a factory implemented in its minimal executable. Upstream preflight runs before the factory creates each divider; autosaveName is bound only once. It starts the upstream `AppState` and returns upstream SwiftUI settings views. The engine is stored with its feature at `OneBoard/Modules/MenuBarOrganizer/Engine`; the former custom organizer has been removed. SwiftPM excludes this directory because the Xcode project builds it separately.

The integration boundary changes application identity, primary-icon/menu ownership, default bar presentation, resource/service paths and shutdown. Item enumeration, capture/image cache, layout, IceBar and input/movement implementation remain the upstream engine. The standalone app delegate, updater and login controls are not started by the embedding host.

Build with Xcode 26 and macOS 26 SDK via `script/build_thaw_engine.sh`. Package.resolved pins upstream dependencies. The host can run on its existing minimum OS; loading this engine requires macOS 26. The script copies the bundle into PlugIns and the XPC service into the containing app's XPCServices, embeds linked frameworks and signs them before the main app. The corresponding source archive includes this project and resources.

The Thaw Bar defaults on only when the host has no Thaw display configuration. Status-item autosave names and third-party relative order are retained. Before any status item is created, first adoption backs up an invalid/missing legacy control-item layout and applies upstream primary=0, divider=1 defaults. Valid existing control-item positions are retained; later launches do not reset them. The legacy preference JSON remains intact, including its ordering and group records; the enable toggle updates only its enabled bit. Subsequent layout edits use upstream Thaw persistence.

A successful build proves linking, not visible icons or functioning menus. Acceptance must use the installed signed OneBoard application and open its actual Thaw Bar.
