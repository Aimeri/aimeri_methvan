# aimeri_methvan — v2.0.3

A standalone FiveM roleplay resource, rebuilt from the original mobile RV rental and lab script. It uses the Aimeri Bridge for player identification, inventory, notifications, targeting and progress. The NUI is included locally; it does **not** need aimeri_tablet.

## v2.0.3 — Synchronized RV smoke

When a cooking session begins, the server publishes its vehicle's smoke state. Each nearby client renders one vehicle-attached local GTA particle effect, including players who enter streaming range after the session starts. Smoke remains continuous between repeat cycles, and continues for a randomly selected 30–60 seconds after completion, cancellation or interruption. Restarting during the linger interval resumes the same effect. Returning or deleting the vehicle clears the effect immediately, and resource stop clears the registry and local particle handles. Smoke is visual only; it does not change any production, inventory or reward calculations.

Edit **Config.Smoke** in config.lua:
- Enabled: true by default; false turns off smoke.
- Asset and Effect: native particle dictionary and effect names.
- Scale: 1.35 by default; increase/decrease to tune plume size.
- LingerMinSeconds / LingerMaxSeconds: default 30 / 60 seconds. Set both to the same number for a fixed duration; set both to zero for no linger.
- RenderDistance: default 150 meters, limited to vehicles actually streamed in on the observer's client.
- RoofOffset: x and y are relative to the vehicle center; z is the offset above its model bounding box roof. Adjust for custom RV models or preferred plume position.

An older customized config.lua without Config.Smoke remains compatible: shared/smoke_config.lua supplies these defaults. Copy the optional config section to customize it. Confirm the plume size and roof position in a live FiveM session; the harness mocks the particle natives and does not render GTA graphics.

## v2.0.2 — Cook quantity selector

The lab defaults to Repeat with the maximum affordable number of in-game cooks. Use the left/right controls or enter a number directly, or select MAX to reset the quantity. One Cook runs exactly one cycle and locks the quantity field; switching back to Repeat restores your previous selection within the current maximum. The maximum is calculated by the server from all required inventory items and is refreshed when the menu opens or the player requests a refresh. A stale or excessive start request is rejected and the menu refreshed. The server validates materials and output capacity during each cycle and stops when the chosen quantity is complete. The HUD includes completed/selected cooks and total output. Setting Config.Production.Repeat to false now defaults the selector to One Cook instead of prohibiting repeat mode.

## v2.0.1 — NUI visibility hotfix

The web document no longer uses a dark root color scheme or a full-screen dimming layer. Only the centered panel and compact production HUD can render. Both are explicitly hidden at document load, and client resource start releases focus and closes both views before player synchronization. The gameplay, bridge and configuration are otherwise unchanged.

When updating from an earlier 2.0.x version, keep your edited config.lua; the Repeat setting now controls the default mode, and a missing Repeat value defaults to Repeat.

## Installation

1. Stop the old resource and remove or disable its ensure entry. Do not run both versions concurrently.
2. Extract the ZIP so the directory containing fxmanifest.lua is named exactly `aimeri_methvan`.
3. Make sure OneSync is enabled, a supported framework/inventory/target provider is running, and `aimeri_bridge` (tested against its supplied v1.0.7 interface) is installed. The resource requires ox_lib directly for its resource-owned callback transport.
4. Ensure dependencies in the correct order. Example for Qbox/ox (use your existing framework and provider start order; do not install a second framework):

   ```cfg
   ensure ox_lib
   ensure qbx_core
   ensure ox_inventory
   ensure ox_target
   ensure qbx_vehiclekeys
   ensure ox_fuel
   ensure aimeri_bridge
   ensure aimeri_methvan
   ```

   QBCore with supported QB or ox providers may be used instead through the bridge. Set the key and fuel adapters in config.lua to match your installed versions. The game inventory must contain every item ID listed in Config.Rental.CurrencyItem, Config.Production.Ingredients and Config.Production.Output. The script does not auto-register or alter those shared inventory definitions.
5. Review config.lua, then start the resource. The server console should print its v2.0.3 initialization message. There is no SQL migration or direct database requirement.

## In-game use

- Approach the configured RV dealer and target the dealer NPC.
- Review rental price, refund, funds, capacity and spawn availability. Rent an RV.
- Park the RV, target the rented vehicle, and enter the configured back seat.
- View the inventory checks in the mobile lab menu and start production.
- While working, a compact HUD shows the current cycle and output earned. The stop key defaults to X (remappable under FiveM Key Bindings).
- When finished, park in the original dealer's return area, fully exit the vehicle, and target the dealer. Select Return RV.
- If a confirmed refund or compensation could not fit in the inventory, visit a dealer and select Claim credits. Uncertain transactions require staff review.
- The /methvan command opens the lab only while in the appropriate accessible RV seat.

## Configuration

| Section | Purpose |
|---|---|
| Config.Dealers | NPC model, location, scenario, one or more RV spawn locations, return area, simultaneous rental limit |
| Config.Rental | Currency item, fee, refund percentage, optional condition-adjusted refund, expiry, disconnect grace and distances |
| Config.Vehicle | Vehicle model/type, label, license plate prefix, seat index, seat count, initial fuel and stationary threshold |
| Config.Production | In-game inventory items, cycle time in milliseconds, default repeat/single selection, stationary requirement, access rules, optional animation |
| Config.Smoke | Enable smoke, particle effect, scale, linger range, render distance, roof offset |
| Config.Interaction | Target and streaming distances, seat entry delay, open command and stop key |
| Config.Integrations | Fuel/keys provider selection and optional local server event hooks |
| Config.Debug | Diagnostic client messages |

Defaults preserve the original dealer location, Journey, 500 Black Money rental fee, 50% refund, initial fuel 80–100%, 5-second back-seat entry, and 10-second cycle. New defaults: owner-only access, stationary production, and a 60-second reconnect grace. Optional expiry, damage-scaled refund, animation and external XP/dispatch hooks are disabled by default. The base refund is 250 and is paid in the original rental currency.

With multiple dealers, each one may define multiple spawn points. Each player may have one active rental; a dealer with a blocked spawn will not charge for an unsuccessful rental. The configured return position and range must be reachable on foot from the dealer. Config.Vehicle.PassengerSeats must match a custom model's passenger seats for the empty vehicle check.

### Keys and fuel

- `Fuel = 'auto'` selects an installed ox_fuel, ps-fuel, LegacyFuel or qb-fuel resource; otherwise it uses native fuel. Explicitly select the correct provider if several are running.
- `Keys = 'auto'` selects qbx_vehiclekeys or qb-vehiclekeys. For older QB installs that only offer the legacy client key event, set `Keys = 'legacy'`. For custom providers, adjust server/integrations.lua.
- Set `RequireKeys = true` if rentals should fail and refund when no supported key grant succeeds. The default is false so installations without a key script can still rent; the client shows a key warning.
- Provider exports differ by installed version. Check the grant/revoke and fuel initialization in your actual server.

### Optional extensions

Experience.Event and Dispatch.Event are your local server events. They are disabled by default and deliberately do not assume the API of a particular tablet, XP or dispatch resource. Configure the event names and register **server-local** handlers in your integration resource (do not expose them as network events). Payloads:
- Experience: source, character ID, category, XP amount
- Dispatch: source, vehicle coordinates, plate

Dispatch has configurable probability and cooldown. Modify server/integrations.lua if your installed integration uses exports or needs a different payload.

## Security and persistence

All charges, vehicle assignments, rental eligibility, return values, inventory requirements, elapsed production time, ingredient debits and output grants are computed on the server. The client requests actions only; there is no client-triggered grant/refund/completion event. The server validates character, network entity, routing bucket, vehicle model, seating, distance, operational state, available items, and appropriate ownership/group access. Per-source request locks and per-rental session locks guard against duplicate operations. The old unrestricted events are intentionally absent.

A local bridge import ensures the bridge export receiver is forwarded correctly. ox_lib callbacks are registered only within this resource, not via the bridge callback-registration export; this avoids sharing callback ownership across resource restart boundaries. No changes to aimeri_bridge are required.

The recovery ledger is stored in this resource's server KVP. For a known rejected transaction, confirmed debits can be recovered at a dealer; a payout in flight at restart is marked uncertain, not automatically retried. Staff should inspect inventory history and the console for uncertain operations or a ledger error. Inventory provider calls are not a single database transaction: a server crash mid-batch or an export that throws after mutating inventory can still require manual reconciliation. Recovery credit storage is not a general persistent rental system.

Active rentals and production sessions are in memory and do not survive a resource/server restart. Running rentals are deleted on a normal resource stop without an automatic return refund, so advise players to return vehicles before a restart. Disconnects receive the configurable grace period; abandoned or expired rentals are deleted without a return refund. This avoids automatic payouts for destroyed/abandoned vehicles. If reconnecting within grace, the same character may recover the existing rental via sync. If server crashes abruptly, staff should check for orphaned vehicles and reconcile affected rentals.

## Verification

- Lua 5.4 syntax validated for all Lua source.
- JavaScript syntax validated with Node. NUI visibility and cook selector regression test (tests/nui_visibility.js) passed using a DOM mock; run with `node tests/nui_visibility.js`.
- Server regression harness in tests/server_mock.lua: 69 checks using mocked FiveM natives, callback transport and inventory. Run from resource directory with `lua5.4 tests/server_mock.lua` (or `lua tests/server_mock.lua` on Lua 5.4).
- The client smoke regression harness (tests/smoke_client_mock.lua) passes 18 simulated checks for local emission, synchronization, range, streaming, expiry, retries and cleanup. Run from the resource directory with `lua5.4 tests/smoke_client_mock.lua`.
- The included harness is a simulation, not a live FXServer test. The final NUI has not been visually rendered in a browser in this environment. 

Live smoke test on your test city:

1. Start dependencies, then aimeri_methvan; confirm no import/callback errors.
2. Target the dealer with a sufficient in-game balance; ensure NUI opens and Esc closes.
3. Rent and confirm the exact payment, networked RV, plate, keys, fuel and target.
4. Move the RV away from the spawn to verify another rental can use it. Confirm duplicate rental or occupied spawn is rejected before charging.
5. Target the RV, enter the back seat, verify the lab NUI, and finish a cycle. Stop with the configured key and confirm no additional reward arrives.
6. Try driving, exiting, dying, exhausting inputs and a full inventory during production.
7. Try returning far from the dealer and with an occupant; neither should pay. Park within the return area and exit; verify refund once.
8. Verify smoke with a second nearby player, including someone who approaches while cooking or within the linger interval; stop cooking and time the linger. Test disconnect/reconnect and resource stop cleanup. For shared access, test with a second player.
