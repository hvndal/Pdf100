# Lifetime unlock: country prices

One product, bought once: `com.pdf100.app.lifetime` (non-consumable, Family Sharing on). It removes ads. Every tool is free with or without it.

| Tier | Rule | US dollar value | Everyday price to pick |
|---|---|---|---|
| 1 | Full price | $6.99 | 6.99 |
| 2 | 30% less than tier 1 | $4.89 | 4.90 (or 4.99) |
| 3 | 30% less than tier 2 | $3.43 | 3.40 (or 3.49) |

Apple's price steps are 10 cents apart up to $10, so 4.90 and 3.40 are the closest matches. Prices are set per country in that country's own currency. The app never contains a price: it shows whatever the App Store returns.

## Which countries go where

This grouping is a starting point based on typical spending on apps. Change it freely.

**Tier 1, 6.99.** United States, Canada, United Kingdom, Ireland, Australia, New Zealand, Germany, Austria, Switzerland, France, Belgium, Netherlands, Luxembourg, Denmark, Sweden, Norway, Finland, Iceland, Japan, Singapore, Hong Kong, Israel, United Arab Emirates, Qatar, Kuwait. Leave any country not listed here or below in tier 1 or set it to tier 3, as you prefer.

**Tier 2, 4.90.** Italy, Spain, Portugal, Greece, Cyprus, Malta, Slovenia, Czechia, Slovakia, Poland, Hungary, Croatia, Estonia, Latvia, Lithuania, Romania, Bulgaria, South Korea, Taiwan, Macao, China mainland, Saudi Arabia, Bahrain, Oman, Chile, Uruguay, Costa Rica, Panama, Mexico, Malaysia, South Africa.

**Tier 3, 3.40.** India, Indonesia, Philippines, Vietnam, Thailand, Pakistan, Sri Lanka, Nepal, Cambodia, Laos, Mongolia, Brazil, Argentina, Colombia, Peru, Ecuador, Bolivia, Paraguay, Venezuela, Guatemala, Honduras, El Salvador, Nicaragua, Dominican Republic, Jamaica, Turkey, Ukraine, Moldova, Georgia, Armenia, Azerbaijan, Kazakhstan, Uzbekistan, Kyrgyzstan, Tajikistan, Serbia, Bosnia and Herzegovina, Montenegro, North Macedonia, Albania, Kosovo, Egypt, Morocco, Tunisia, Algeria, Jordan, Lebanon, Iraq, Nigeria, Kenya, Ghana, Tanzania, Uganda, Rwanda, Senegal, Côte d'Ivoire, Cameroon, Zambia, Zimbabwe, Mozambique, Angola, and other countries in Africa.

## Setting it up in App Store Connect

1. Open the app, then In-App Purchases, and create a **Non-Consumable** with the product ID above. The ID must match exactly.
2. Under Price Schedule, choose **United States** as the base country and **$6.99** as the price. Apple fills in every other country.
3. Edit the prices for the tier 2 countries and pick the point closest to $4.90 in each local currency. Do the same for tier 3 with $3.40.
4. Turn on Family Sharing, add the display name "PDF 100 Lifetime" and the description "Removes all ads, forever. One payment.", and add a screenshot of the unlock screen for review.

Countries you set by hand stay at that price. Apple won't adjust them when exchange rates change, so look at them once or twice a year.
