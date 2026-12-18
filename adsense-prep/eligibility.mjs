// First-party eligibility gate for an isolated, consented editorial surface.
// This module never loads an ad or transmits information. Default: deny.
export function mayShowAd({enabled=false, approved=false, consent=false, entitlement=null, accountId=null, authenticated=false, surface="", now=Date.now()} = {}) {
  if (enabled !== true || approved !== true || consent !== true || authenticated !== true || surface !== "editorial") return false;
  if (typeof accountId !== "string" || !accountId || !entitlement || entitlement.error || entitlement.installed !== true) return false;
  if (entitlement.forId !== accountId || entitlement.profileId !== accountId || entitlement.plan !== "free") return false;
  if (!Number.isFinite(entitlement.at) || !Number.isFinite(now) || entitlement.at > now || now - entitlement.at >= 30000) return false;
  return true;
}
