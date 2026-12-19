import { useEffect, useRef } from 'react'
import { useTranslation } from 'react-i18next'
import { useOnlineStatus } from '../hooks/useOnlineStatus'
import { toast } from './Toast'
import { getCurrentUser } from '../utils/auth'
import { submitCheckIn } from '../utils/supabaseCheckins'
import { getPendingOfflineCheckIns, removePendingOfflineCheckIn, updatePendingOfflineCheckIn } from '../utils/offlineCheckins'

// Persistent banner while offline + a one-shot "back online" toast on
// reconnect. Mounted once in App.tsx so every screen gets it for free.
export default function OfflineBanner() {
  const { t } = useTranslation()
  const online = useOnlineStatus()
  const wasOffline = useRef(false)
  const syncing = useRef(false)

  useEffect(() => {
    if (!online) {
      wasOffline.current = true
    } else if (wasOffline.current) {
      wasOffline.current = false
      toast(t('common.backOnline'), 'success')
    }
  }, [online, t])

  useEffect(() => {
    if (!online || syncing.current) return
    const user = getCurrentUser()
    if (!user?.userId) return
    syncing.current = true
    void (async () => {
      try {
        const pending = await getPendingOfflineCheckIns(user.userId)
        for (const item of pending) {
          if (item.member.id !== user.userId) continue
          const result = await submitCheckIn(item)
          if (result.ok) {
            await removePendingOfflineCheckIn(user.userId, item.id)
          } else if (result.reason !== 'rpc_error') {
            await updatePendingOfflineCheckIn(user.userId, item.id, { lastError: result.reason })
          }
        }
      } catch { /* keep any unsent entries for the next reconnect */ }
      finally { syncing.current = false }
    })()
  }, [online])

  if (online) return null
  return (
    <div className='offline-banner' role='status'>
      {t('common.offlineBanner')}
    </div>
  )
}
