// NOT shipped as a browser script. Preparation for a separately reviewed, isolated ad integration.
// Defaults to deny, including when the service is unreachable. Do not use hdmRefreshPlan's stale-cache fallback.
export const EDITORIAL_PATHS = Object.freeze(["/guides/life-path","/guides/life-path.html","/guides/compatibility","/guides/compatibility.html","/guides/first-date","/guides/first-date.html","/guides/communication","/guides/communication.html","/guides/safe-dating","/guides/safe-dating.html","/guides/profile","/guides/profile.html"]);
export const ADS_ENABLED = false; // Requires separate approval, site approval, and privacy/CMP integration.
export function canRequestEditorialAd({enabled = ADS_ENABLED, siteApproved, autoAdsOff, cmpCanRequestAds, path, signedIn, entitlement, entitlementFetchedAt, now = Date.now(), articleReady, visible, approvedSlot, isolatedContext} = {}) {
  return enabled === true && siteApproved === true && autoAdsOff === true &&
    cmpCanRequestAds === true && isolatedContext === true && signedIn === true &&
    articleReady === true && visible === true && EDITORIAL_PATHS.includes(path) &&
    typeof approvedSlot === 'string' && /^\d+$/.test(approvedSlot) &&
    entitlement?.plan === 'free' && entitlement?.verified === true &&
    Number.isFinite(entitlementFetchedAt) && now >= entitlementFetchedAt &&
    now - entitlementFetchedAt <= 5000;
}
