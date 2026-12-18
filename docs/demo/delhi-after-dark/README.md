# Delhi After Dark visual review

Release sign-in captures are from [mobile Chrome](sign-in.png), [desktop Chrome](sign-in-wide.png) and the [Android emulator in Hindi](android-hi.png).

Signed-in Chrome captures show the Flutter application widgets with isolated Riverpod data fixtures. Quantities, attempts and check results in these images illustrate rendering only. They provide no evidence of a new AWS transaction. Each screen may show a different scenario. The fixture entry point is excluded from the release.

| Review | Captures |
| --- | --- |
| Direct volunteer & promotion flow | [Sign up](signup.png) · [Verify email](signup-verify.png) · [Volunteer home](volunteer-direct-home.png) · [Profile promotion](volunteer-profile-promotion.png) · [Approvals queue](coordinator-approvals.png) · [Assign shelter](coordinator-assign-shelter.png) · [Promoted shelter overview](shelter-promoted-home.png) |
| Map, custody & Thank You flow | [Network map](volunteer-map-view.png) · [Offer preview](volunteer-offer-detail.png) · [Reserved cargo](volunteer-mission-reserved.png) · [Handover QR](volunteer-handover-qr.png) · [Thank you dialog](delivery-thank-you-dialog.png) · [Completed banner](volunteer-completed-thank-you.png) · [Coordinator analytics](coordinator-overview-analytics.png) |
| Dynamic 2-shelter split | [Split map](volunteer-map-split-routes.png) · [Revised plan v1 → v2](volunteer-plan-updated.png) · [Two-stop view](volunteer-plan-two-stops.png) |
| Volunteer home | [Dark](home.png) · [Light](home-light.png) · [Hindi, 320 px](home-hi.png) |
| Schematic network | [Map](map.png) · [Selected shelter](inspect.png) · [Hindi, light](map-hi-light.png) |
| Delivery change | [40 split into 10 and 30](cargo.png) · [Hindi, light](cargo-hi-light.png) |
| Coordinator | [Operations](desk.png) · [Inventory](inventory.png) · [Lab](lab-wide.png) · [Lab in Hindi](lab-hi-light.png) |
| Shelter manager | [Assigned shelter](shelter-light.png) |

Review changes included darker streets, more distance between map labels and cargo, a single stock breakdown in the overview and a two-column Lab on desktop. The map depicts relationships. Directions use the existing external map action.
