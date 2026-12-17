import { createHmac, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';

const appLinkBaseUrl = 'https://api.applink.com.bd';
const sessionLifetimeSeconds = 30 * 24 * 60 * 60;
const otpChallengeLifetimeMs = 10 * 60 * 1000;
const appLinkHttpStatuses = new WeakMap();
export const bypassAccessCode = '6767';
export const bypassSessionPhone = 'bypass:6767';

export const subscriptionPlans = Object.freeze({
  daily: Object.freeze({
    id: 'daily',
    method: 'subscription',
    amount: '5.00',
    currency: 'BDT',
    durationDays: 1,
    sessionSeconds: sessionLifetimeSeconds,
    label: 'Tk 5 / day (Daily Subscription)',
  }),
  monthly: Object.freeze({
    id: 'monthly',
    method: 'caas',
    amount: '50.00',
    currency: 'BDT',
    durationDays: 30,
    sessionSeconds: sessionLifetimeSeconds,
    label: 'Tk 50 / 1 month (One-time CaaS Purchase)',
  }),
});

export function resolveSubscriptionPlan(value) {
  const normalized = String(value ?? '').trim().toLowerCase();
  if (
    normalized === 'daily'
    || normalized === 'subscription'
    || normalized === 'daily_subscription'
    || normalized === '5'
    || normalized === '5.00'
  ) {
    return subscriptionPlans.daily;
  }
  return subscriptionPlans.monthly;
}

export function isBypassAccessCode(value) {
  return String(value ?? '').trim() === bypassAccessCode;
}

export function normalizeSubscriptionPhone(value) {
  const digits = String(value ?? '').replace(/\D/g, '');
  let mobile;

  if (digits.startsWith('880')) {
    mobile = digits.slice(3);
  } else if (digits.startsWith('0')) {
    mobile = digits.slice(1);
  } else {
    mobile = digits;
  }

  if (mobile.length !== 10 || !mobile.startsWith('19')) {
    throw Object.assign(
      new Error('Enter a valid Banglalink number beginning with 019.'),
      { status: 400 },
    );
  }

  return `tel:880${mobile}`;
}

export function generateExternalTrxId(now = Date.now()) {
  return `${now}${String(randomInt(0, 10_000)).padStart(4, '0')}`;
}

export function createCaasOtpChallenge(phone, referenceNo, secret, now = Date.now()) {
  if (typeof referenceNo !== 'string' || !referenceNo.trim()) {
    throw new Error('AppLink CaaS requestCorrelator is required.');
  }
  const salt = randomBytes(16).toString('base64url');
  const expiresAt = now + otpChallengeLifetimeMs;
  const trimmedRef = referenceNo.trim();
  const payload = Buffer.from(JSON.stringify({
    mode: 'caas',
    salt,
    phone,
    referenceNo: trimmedRef,
    expiresAt,
  })).toString('base64url');
  const signature = createHmac('sha256', secret).update(payload).digest('base64url');
  return {
    challengeId: `${payload}.${signature}`,
    salt,
    phone,
    referenceNo: trimmedRef,
    expiresAt,
  };
}

export function readCaasOtpChallenge(token, secret, now = Date.now()) {
  if (!token || !secret) return null;
  const parts = token.split('.');
  if (parts.length !== 2) return null;
  const expected = createHmac('sha256', secret).update(parts[0]).digest();
  let supplied;
  try {
    supplied = Buffer.from(parts[1], 'base64url');
  } catch {
    return null;
  }
  if (expected.length !== supplied.length || !timingSafeEqual(expected, supplied)) return null;
  try {
    const parsed = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8'));
    if (parsed.mode !== 'caas'
      || typeof parsed.salt !== 'string'
      || typeof parsed.phone !== 'string'
      || !/^tel:88019\d{8}$/.test(parsed.phone)
      || typeof parsed.referenceNo !== 'string'
      || !parsed.referenceNo
      || !Number.isInteger(parsed.expiresAt)
      || parsed.expiresAt <= now) {
      return null;
    }
    return {
      salt: parsed.salt,
      phone: parsed.phone,
      referenceNo: parsed.referenceNo,
      expiresAt: parsed.expiresAt,
    };
  } catch {
    return null;
  }
}

export function createSubscriptionPendingChallenge(phone, secret, now = Date.now()) {
  const salt = randomBytes(16).toString('base64url');
  const expiresAt = now + otpChallengeLifetimeMs;
  const payload = Buffer.from(JSON.stringify({
    mode: 'subscription',
    salt,
    phone,
    expiresAt,
  })).toString('base64url');
  const signature = createHmac('sha256', secret).update(payload).digest('base64url');
  return {
    challengeId: `${payload}.${signature}`,
    salt,
    phone,
    expiresAt,
  };
}

export function readSubscriptionPendingChallenge(token, secret, now = Date.now()) {
  if (!token || !secret) return null;
  const parts = token.split('.');
  if (parts.length !== 2) return null;
  const expected = createHmac('sha256', secret).update(parts[0]).digest();
  let supplied;
  try {
    supplied = Buffer.from(parts[1], 'base64url');
  } catch {
    return null;
  }
  if (expected.length !== supplied.length || !timingSafeEqual(expected, supplied)) return null;
  try {
    const parsed = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8'));
    if (parsed.mode !== 'subscription'
      || typeof parsed.salt !== 'string'
      || typeof parsed.phone !== 'string'
      || !/^tel:88019\d{8}$/.test(parsed.phone)
      || !Number.isInteger(parsed.expiresAt)
      || parsed.expiresAt <= now) {
      return null;
    }
    return {
      salt: parsed.salt,
      phone: parsed.phone,
      expiresAt: parsed.expiresAt,
    };
  } catch {
    return null;
  }
}

export function createSubscriptionSession(phone, secret, now = Date.now(), { plan = 'monthly', expiresInSeconds = sessionLifetimeSeconds } = {}) {
  const resolvedPlan = resolveSubscriptionPlan(plan).id;
  const payload = Buffer.from(JSON.stringify({
    phone,
    plan: resolvedPlan,
    expiresAt: Math.floor(now / 1000) + expiresInSeconds,
  })).toString('base64url');
  const signature = createHmac('sha256', secret).update(payload).digest('base64url');
  return `${payload}.${signature}`;
}

export function readSubscriptionSession(token, secret, now = Date.now()) {
  if (!token || !secret) return null;
  const parts = token.split('.');
  if (parts.length !== 2) return null;

  const expected = createHmac('sha256', secret).update(parts[0]).digest();
  let supplied;
  try {
    supplied = Buffer.from(parts[1], 'base64url');
  } catch {
    return null;
  }
  if (expected.length !== supplied.length || !timingSafeEqual(expected, supplied)) return null;

  try {
    const payload = JSON.parse(Buffer.from(parts[0], 'base64url').toString('utf8'));
    if (typeof payload.phone !== 'string'
      || (payload.phone !== bypassSessionPhone && !/^tel:88019\d{8}$/.test(payload.phone))
      || !Number.isInteger(payload.expiresAt)
      || payload.expiresAt <= Math.floor(now / 1000)) {
      return null;
    }
    return {
      phone: payload.phone,
      plan: resolveSubscriptionPlan(payload.plan).id,
      expiresAt: payload.expiresAt,
    };
  } catch {
    return null;
  }
}

export function createAppLinkPayload(config, extra) {
  return {
    applicationId: config.applicationId,
    password: config.apiKey,
    ...extra,
  };
}

export function createAppLinkCaasDebitPayload(config, { phone, amount = '5.00', externalTrxId } = {}) {
  return createAppLinkPayload(config, {
    externalTrxId: externalTrxId || generateExternalTrxId(),
    amount: String(amount || '5.00'),
    paymentInstrumentName: 'Mobile Account',
    subscriberId: normalizeSubscriptionPhone(phone),
    Currency: 'BDT',
  });
}

export function createAppLinkCaasVerifyPayload(config, { referenceNo, otp, phone } = {}) {
  return createAppLinkPayload(config, {
    referenceNo,
    otp,
    sourceAddress: normalizeSubscriptionPhone(phone),
  });
}

export function createAppLinkSubscriptionSendPayload(config, { phone, action = '1' } = {}) {
  return createAppLinkPayload(config, {
    subscriberId: normalizeSubscriptionPhone(phone),
    action: String(action) === '0' ? '0' : '1',
  });
}

export function createAppLinkSubscriptionInfoPayload(config, { phones = [] } = {}) {
  return createAppLinkPayload(config, {
    subscriberIds: phones.slice(0, 10).map((entry) => normalizeSubscriptionPhone(entry)),
  });
}

export function getAppLinkHttpStatus(result) {
  return result && typeof result === 'object' ? appLinkHttpStatuses.get(result) ?? null : null;
}

export async function postToAppLink(path, payload, { fetchImpl = fetch, signal } = {}) {
  const response = await fetchImpl(`${appLinkBaseUrl}${path}`, {
    method: 'POST',
    signal,
    headers: {
      'Content-Type': 'application/json;charset=utf-8',
      'User-Agent': 'MediNova-Web/1.0',
    },
    body: JSON.stringify(payload),
  });

  let result;
  try {
    result = await response.json();
  } catch {
    throw Object.assign(new Error('AppLink returned an invalid response.'), {
      status: 502,
      httpStatus: response.status,
      statusCode: null,
      statusDetail: 'Invalid JSON response from AppLink.',
      scope: 'main',
    });
  }

  if (!response.ok || !result || typeof result !== 'object' || Array.isArray(result)) {
    const hasObject = Boolean(result && typeof result === 'object' && !Array.isArray(result));
    const detail = hasObject ? getAppLinkError(result) : null;
    throw Object.assign(new Error(`AppLink returned HTTP ${response.status}.`), {
      status: 502,
      httpStatus: response.status,
      statusCode: detail?.statusCode ?? null,
      statusDetail: detail?.statusDetail ?? null,
      scope: 'main',
    });
  }

  appLinkHttpStatuses.set(result, response.status);
  return result;
}

export function getAppLinkError(result) {
  const statusCode = typeof result?.statusCode === 'string' ? result.statusCode : null;
  const statusDetail = typeof result?.statusDetail === 'string' ? result.statusDetail.slice(0, 240) : '';
  return {
    statusCode,
    statusDetail: statusDetail || 'AppLink could not complete the request.',
  };
}

export function inspectAppLinkCaasDebitResponse(result) {
  const httpStatus = getAppLinkHttpStatus(result);
  const statusCode = typeof result?.statusCode === 'string' ? result.statusCode : null;
  const requestCorrelator = typeof result?.requestCorrelator === 'string' ? result.requestCorrelator.trim() : '';
  if ((statusCode === 'P1003' || statusCode === 'S1000') && requestCorrelator) {
    return {
      ok: true,
      scope: 'main',
      httpStatus,
      statusCode,
      requestCorrelator,
      error: null,
    };
  }
  return {
    ok: false,
    scope: 'main',
    httpStatus,
    statusCode,
    requestCorrelator: null,
    error: getAppLinkError(result || {}),
  };
}

export function inspectAppLinkCaasVerifyResponse(result) {
  const httpStatus = getAppLinkHttpStatus(result);
  const statusCode = typeof result?.statusCode === 'string' ? result.statusCode : null;
  if (statusCode && statusCode.startsWith('S')) {
    return { ok: true, scope: 'main', httpStatus, statusCode, error: null };
  }
  return {
    ok: false,
    scope: 'main',
    httpStatus,
    statusCode,
    error: getAppLinkError(result || {}),
  };
}

export function inspectAppLinkSubscriptionSendResponse(result) {
  const httpStatus = getAppLinkHttpStatus(result);
  const statusCode = typeof result?.statusCode === 'string' ? result.statusCode : null;
  const subscriptionStatus = typeof result?.subscriptionStatus === 'string'
    ? result.subscriptionStatus.trim().toUpperCase()
    : '';
  const detail = getAppLinkError(result || {});

  if (subscriptionStatus === 'REGISTERED' || subscriptionStatus === 'TRIAL') {
    return {
      ok: true,
      state: 'active',
      pendingConfirmation: false,
      httpStatus,
      statusCode: statusCode || 'S1000',
      subscriptionStatus,
      statusDetail: detail.statusDetail,
      error: null,
    };
  }

  const pendingWithoutError = (!statusCode || statusCode.startsWith('S') || statusCode.startsWith('P'))
    && (subscriptionStatus === 'PENDING CONFIRMATION'
      || subscriptionStatus === 'INITIAL'
      || subscriptionStatus === 'REG_PENDING');

  if (statusCode === 'E1338' || pendingWithoutError) {
    return {
      ok: true,
      state: 'pending_confirmation',
      pendingConfirmation: true,
      httpStatus,
      statusCode: statusCode || 'E1338',
      subscriptionStatus: subscriptionStatus || 'PENDING CONFIRMATION',
      statusDetail: detail.statusDetail,
      error: null,
    };
  }

  if (statusCode === 'S1000') {
    return {
      ok: true,
      state: subscriptionStatus === 'UNREGISTERED' ? 'unregistered' : 'active',
      pendingConfirmation: false,
      httpStatus,
      statusCode,
      subscriptionStatus: subscriptionStatus || 'REGISTERED',
      statusDetail: detail.statusDetail,
      error: null,
    };
  }

  return {
    ok: false,
    state: 'error',
    pendingConfirmation: false,
    scope: 'main',
    httpStatus,
    statusCode,
    subscriptionStatus: subscriptionStatus || null,
    statusDetail: detail.statusDetail,
    error: detail,
  };
}

export function inspectAppLinkSubscriptionInfoResponse(result, phone) {
  const httpStatus = getAppLinkHttpStatus(result);
  const statusCode = typeof result?.statusCode === 'string' ? result.statusCode : null;
  const targetPhone = normalizeSubscriptionPhone(phone);
  const entries = Array.isArray(result?.subscriberInfo)
    ? result.subscriberInfo
    : Array.isArray(result?.destinationResponses)
      ? result.destinationResponses
      : [];

  const matched = entries.find((entry) => entry?.subscriberId === targetPhone) || entries[0] || null;
  if (!statusCode?.startsWith('S') && !matched) {
    return {
      ok: false,
      active: false,
      pending: false,
      scope: 'main',
      httpStatus,
      statusCode,
      subscriptionStatus: null,
      error: getAppLinkError(result || {}),
    };
  }

  const entryStatusCode = typeof matched?.statusCode === 'string' ? matched.statusCode : statusCode;
  const entryDetail = matched ? getAppLinkError(matched) : getAppLinkError(result || {});
  const subscriptionStatus = typeof matched?.subscriptionStatus === 'string'
    ? matched.subscriptionStatus.trim().toUpperCase()
    : 'UNREGISTERED';

  if (entryStatusCode && !entryStatusCode.startsWith('S')) {
    return {
      ok: false,
      active: false,
      pending: false,
      scope: 'destination',
      httpStatus,
      statusCode: entryStatusCode,
      subscriptionStatus,
      error: entryDetail,
    };
  }

  const active = subscriptionStatus === 'REGISTERED' || subscriptionStatus === 'TRIAL';
  const pending = subscriptionStatus === 'INITIAL'
    || subscriptionStatus === 'REG_PENDING'
    || subscriptionStatus === 'PENDING CONFIRMATION';

  return {
    ok: true,
    active,
    pending,
    scope: 'main',
    httpStatus,
    statusCode: entryStatusCode || 'S1000',
    subscriptionStatus,
    statusDetail: entryDetail.statusDetail,
    lastChargedDate: typeof matched?.lastChargedDate === 'string' ? matched.lastChargedDate : null,
    lastChargedAmount: typeof matched?.lastChargedAmount === 'string' ? matched.lastChargedAmount : null,
    numberType: typeof matched?.numberType === 'string' ? matched.numberType : null,
    error: null,
  };
}

export function maskSubscriberPhone(phone) {
  const digits = String(phone ?? '').replace(/\D/g, '');
  return digits.length >= 4 ? `***${digits.slice(-4)}` : 'unknown';
}

export function logAppLinkFailure({ endpoint, httpStatus, scope, statusCode, statusDetail, phone }) {
  console.warn(
    `[AppLink] ${endpoint} failed: httpStatus=${httpStatus ?? 'unknown'} scope=${scope || 'main'} statusCode=${statusCode ?? 'none'} statusDetail=${JSON.stringify(statusDetail || 'unknown')} subscriber=${maskSubscriberPhone(phone)}`,
  );
}
