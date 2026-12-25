import i18n from '../lib/i18n'
import { faceReasonKey } from './faceCheckIn'
import { friendlyErrorMessage } from './network'

/** Plain wording for any check-in the server refused. */
export function checkInReasonText(result): string {
  const faceKey = faceReasonKey(result.reason)
  if (faceKey) return i18n.t(faceKey)
  switch (result.reason) {
    case 'outside_fence':        return i18n.t('checkin.reasons.outsideFence')
    case 'invalid_qr_token':     return i18n.t('checkin.reasons.invalidQrToken')
    case 'qr_expired':           return i18n.t('checkin.reasons.qrExpired')
    case 'missing_qr_token':     return i18n.t('checkin.reasons.missingQrToken')
    case 'missing_pin':          return i18n.t('checkin.reasons.missingPin')
    case 'wrong_pin':            return result.attempts_left == null
      ? i18n.t('checkin.reasons.wrongPinRetry')
      : i18n.t('checkin.reasons.wrongPin', { count: result.attempts_left })
    case 'locked_out':           return i18n.t('checkin.reasons.lockedOut', { time: new Date(result.lockout_until).toLocaleTimeString() })
    case 'pin_not_set':          return i18n.t('checkin.reasons.pinNotSet')
    case 'event_paused':         return i18n.t('checkin.reasons.eventPaused')
    case 'event_ended':          return i18n.t('checkin.reasons.eventEnded')
    case 'not_started':          return result.opens_at
                                   ? i18n.t('checkin.reasons.notStartedAt', { time: new Date(result.opens_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }) })
                                   : i18n.t('checkin.reasons.notStarted')
    case 'role_not_allowed':
    case 'not_eligible':         return i18n.t('checkin.reasons.notEligible')
    case 'method_not_allowed':   return i18n.t('checkin.reasons.methodNotAllowed')
    case 'event_not_active':     return i18n.t('checkin.reasons.eventNotActive', { status: result.status?.toLowerCase() || 'not active' })
    case 'event_not_found':      return i18n.t('checkin.eventNotFound')
    case 'device_already_used':
      return result.claimed_by_name
        ? i18n.t('checkin.reasons.deviceUsedBy', { name: result.claimed_by_name })
        : i18n.t('checkin.reasons.deviceAlreadyUsed')
    case 'phone_not_yours':      return i18n.t('phoneLock.notYours')
    case 'phone_of_other':       return result.claimed_by_name
                                   ? i18n.t('phoneLock.ofOther', { name: result.claimed_by_name })
                                   : i18n.t('phoneLock.ofOtherGeneric')
    case 'phone_unknown':        return i18n.t('phoneLock.unknown')
    case 'identity_required':    return i18n.t('checkin.reasons.identityRequired')
    case 'identity_mismatch':    return i18n.t('checkin.reasons.identityMismatch')
    case 'already_checked_in':   return i18n.t('checkin.reasons.alreadyCheckedIn')
    case 'unsupported_method':   return i18n.t('checkin.reasons.unsupportedMethod')
    case 'server_error':         return friendlyErrorMessage(result.detail, i18n.t('checkin.reasons.serverError'))
    case 'rpc_error':
    case 'db_error':             return friendlyErrorMessage(result.error, i18n.t('checkin.reasons.serverError'))
    default:                     return result.reason || i18n.t('checkin.reasons.failed')
  }
}
