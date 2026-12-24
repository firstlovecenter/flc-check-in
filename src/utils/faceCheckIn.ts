import { isFaceSetUp } from './supabaseCheckins'

/** Also cleared by logout(), so "Not now" lasts until the person signs out. */
export const FACE_SETUP_SKIPPED_KEY = 'flc:faceSetupSkipped'

/** Right after sign-in the connection or session may not be ready, so a missing answer is retried. */
export async function isFaceSetUpAfterSignIn(isCancelled: () => boolean): Promise<boolean | null> {
  for (const waitMs of [0, 2000, 5000, 15000]) {
    await new Promise((resolve) => setTimeout(resolve, waitMs))
    if (isCancelled()) return null
    const saved = await isFaceSetUp().catch(() => null)
    if (saved !== null) return saved
  }
  return null
}

/** Wording for refusals that only face scans can get. Undefined for the ones every method shares. */
export function faceReasonKey(reason?: string): string | undefined {
  switch (reason) {
    case 'face_unclear': return 'face.reasons.unclear'
    case 'face_no_match': return 'face.reasons.noMatch'
    case 'face_not_set_up': return 'face.reasons.notSetUp'
    case 'face_already_set': return 'face.reasons.alreadySet'
    case 'face_locked': return 'face.reasons.locked'
    case 'own_face': return 'face.reasons.ownFace'
    case 'not_your_member': return 'face.reasons.notYourMember'
    case 'no_saved_face': return 'face.reasons.noSavedFace'
    case 'admin_outside_fence': return 'face.reasons.tabletAway'
    case 'forbidden': return 'face.reasons.notManager'
    default: return undefined
  }
}
