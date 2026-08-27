# Graph Report - stripe-ios  (2026-08-27)

## Corpus Check
- Large corpus: 4935 files · ~6,170,333 words. Semantic extraction will be expensive (many Claude tokens). Consider running on a subfolder.

## Summary
- 38216 nodes · 88260 edges · 1099 communities (1034 shown, 65 thin omitted)
- Extraction: 88% EXTRACTED · 12% INFERRED · 0% AMBIGUOUS · INFERRED: 10197 edges (avg confidence: 0.84)
- Token cost: 0 input · 0 output

## Community Hubs (Navigation)
- Community 0

## God Nodes (most connected - your core abstractions)
1. `StripeCore` - 1030 edges
2. `XCTAssertEqual()` - 873 edges
3. `XCTest` - 497 edges
4. `StripePayments` - 490 edges
5. `StripeUICore` - 485 edges
6. `StripePaymentSheet` - 429 edges
7. `STPPaymentMethod` - 316 edges
8. `StripeAPI` - 299 edges
9. `UIView` - 296 edges
10. `StripeCoreTestUtils` - 276 edges

## Surprising Connections (you probably didn't know these)
- `.stp_queryItemsDictionary` --calls--> `URLQueryItem`  [INFERRED]
  StripeCore/StripeCore/Source/Categories/NSURLComponents+Stripe.swift → Example/CryptoOnramp Example/CryptoOnramp Example/Example API Bindings/APIClient+Crypto_V1.swift
- `.amountToReceiveText` --calls--> `NSNumber`  [INFERRED]
  Example/CryptoOnramp Example/CryptoOnramp Example/PaymentSummaryView.swift → StripeCore/StripeCore/Source/Helpers/URLEncoder.swift
- `.fc_nativeConnectAccountsButton` --calls--> `XCTAssert()`  [INFERRED]
  Example/FinancialConnections Example/FinancialConnectionsUITests/XCUIApplication+Extensions.swift → StripeIdentity/StripeIdentityTests/Helpers/IdentityAnalyticsClientTestHelpers.swift
- `.isLoading` --references--> `UIActivityIndicatorView`  [INFERRED]
  Example/Non-Card Payment Examples/Non-Card Payment Examples/BoletoExampleViewController.swift → StripeCore/StripeCore/Source/UI/UIActivityIndicatorView+Stripe.swift
- `.isLoading` --references--> `UIActivityIndicatorView`  [INFERRED]
  Example/PaymentSheet Example/PaymentSheet Example/EmbeddedPlaygroundViewController.swift → StripeCore/StripeCore/Source/UI/UIActivityIndicatorView+Stripe.swift

## Import Cycles
- None detected.


> Полный отчёт — 5047 строк, из них 5000 — перечисление 1099 сообществ.
> Здесь оставлены только сводка, узлы-боги и неожиданные связи.
