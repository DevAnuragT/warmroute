# WarmRoute | Winter Hacks · Blanket Run

## The problem

Families travelling to Delhi for medical care often need somewhere warm to sleep near the hospital. In December 2025, [The Tribune](https://www.tribuneindia.com/news/delhi/why-hundreds-sleep-outside-aiims-at-night) reported that the Ashray shelter at AIIMS hosted 300–400 people on weekdays and nearly 700 on Sundays. Those figures describe one shelter. Our demo asks how volunteers can get donated blankets to the right shelter as needs change during a trip.

## What we built

WarmRoute connects collection points, volunteers and shelter managers through a bilingual Flutter app. Volunteers see available bundles and nearby requests. Shelter managers update demand and confirm what arrives. Coordinators can trace each pickup, delivery and exception.

In our simulated South Delhi run, Green Park starts with 50 blankets. A volunteer picks up 40 for AIIMS. When its outstanding need drops to 10, WarmRoute redirects the other 30 to Safdarjung. The volunteer accepts the revised route. Each shelter confirms its share. The final count is **40 delivered, 10 available and zero in transit**. The scenario uses demo records and makes no claim of a hospital partnership or real-world deliveries.

## Where AWS fits

AWS Amplify hosts the web client. Amazon Cognito handles sign-in. API Gateway passes authenticated requests to Go functions on AWS Lambda. A conditional DynamoDB transaction reserves stock and commits shelter demand together. DynamoDB Streams triggers a route update when demand changes. A scheduled worker revisits pending work and expires uncollected reservations.

## What we verified

In a separate [Operations Lab run](demo/audit-release/README.md), two concurrent workers tried to claim the same bundle. [One succeeded and one received a conflict](demo/audit-release/stage1.png). The [revised plan](demo/audit-release/stage4.png) preserved all 40 blankets. [Replaying the winning request](demo/audit-release/stage6.png) left the inventory and ten-event history unchanged. The Lab uses isolated records and the same transaction services as the pilot.

## Follow the evidence

The [volunteer map](demo/delhi-after-dark/volunteer-map-view.png) and [revised route](demo/delhi-after-dark/volunteer-plan-updated.png) illustrate the interface with fixtures. The deployed pilot’s separate receipt histories show [10 at AIIMS](demo/audit-release/shelter-detail.png) and [30 at Safdarjung](demo/audit-release/shelter2-detail.png). A separate local race test recorded one winner and 99 conflicts across 100 contenders. These results establish the tested behavior and do not estimate production throughput.

## Tools and credits

We used OpenAI Codex for coding, review, testing, documentation and demo preparation. The team selected the relief scenario and workflows. [Architecture](ARCHITECTURE.md) describes the system. [Project credits](../README.md#credits) link to dependencies and services.
