import { useEffect, useRef, useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { useTranslation } from 'react-i18next'
import { cn } from '../lib/utils'
import { ProfileRoleCard } from './ui/PoimenPrimitives'
import { useChurchFocus } from '../contexts/ChurchFocusContext'
import type { RoleScope } from '../utils/roleScopes'

function cap(s: string) { return s.charAt(0).toUpperCase() + s.slice(1) }

function pillLabel(hat: RoleScope | null, allLabel: string, adminLabel: string, leaderLabel: string): string {
  if (!hat) return allLabel
  return `${hat.name} · ${cap(hat.level)} ${hat.source === 'admin' ? adminLabel : leaderLabel}`
}

interface Props {
  /** Rendered when the user holds no role at all. */
  fallback?: ReactNode
  /** `full` — labelled pill card for Home.
   *  `compact` — compact header pill for TopBar on secondary screens. */
  variant?: 'full' | 'compact'
  className?: string
  /** On an event page: shows and changes the role for that event only. */
  event?: { id: string; hat: RoleScope | null }
}

/**
 * Church in Focus — Poimen-style active-role pill that opens a visual 2-column
 * grid of ProfileRoleCard tiles across every church/role hat the user holds.
 */
export default function ChurchScopeSwitcher({
  fallback,
  variant = 'full',
  className,
  event,
}: Props) {
  const { t } = useTranslation()
  const focus = useChurchFocus()
  const { availableHats } = focus
  const focusedHat = event ? event.hat : focus.focusedHat
  const setFocusedHat = (hat: RoleScope | null) => {
    if (!event) focus.setFocusedHat(hat)
    else if (hat) focus.setEventHat(event.id, hat)
  }
  const [open, setOpen] = useState(false)
  const [menuOrigin, setMenuOrigin] = useState<string>('top center')
  const triggerRef = useRef<HTMLButtonElement>(null)

  useEffect(() => {
    if (!open) return
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setOpen(false)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [open])

  if (availableHats.length === 0) return fallback ? <>{fallback}</> : null

  const label = pillLabel(
    focusedHat,
    t('nav.allRolesViewOnly'),
    t('nav.admin'),
    t('nav.leader'),
  )
  const canSwitch = availableHats.length > 0

  return (
    <>
      <div className={cn(variant === 'compact' ? 'shrink-0' : 'w-full', className)}>
        {variant === 'full' && (
          <p className='mb-1.5 flex items-center gap-1.5 text-[11px] font-semibold uppercase tracking-wider text-muted-foreground'>
            <span aria-hidden className='size-1.5 rounded-full bg-primary' />
            {t('nav.churchInFocus')}
          </p>
        )}
        <button
          ref={triggerRef}
          type='button'
          onClick={() => {
            if (!canSwitch) return
            const rect = triggerRef.current?.getBoundingClientRect()
            if (rect && typeof window !== 'undefined') {
              const originX = rect.left + rect.width / 2 < window.innerWidth / 2 ? 'left' : 'right'
              const originY = rect.top < window.innerHeight / 2 ? 'top' : 'bottom'
              setMenuOrigin(`${originY} ${originX}`)
            }
            setOpen(true)
          }}
          aria-label={t('nav.selectChurchInFocus')}
          aria-expanded={open}
          className={cn(
            'inline-flex cursor-pointer items-center gap-1.5 rounded-full border border-primary/35 bg-primary/12 text-primary transition-colors hover:bg-primary/18 active:scale-[0.98]',
            variant === 'compact'
              ? 'h-9 max-w-[190px] px-3 text-xs font-semibold'
              : 'w-full justify-between px-3.5 py-2 text-xs font-semibold sm:w-auto sm:min-w-[220px]',
          )}
        >
          <span className='truncate'>{label}</span>
          <svg viewBox='0 0 24 24' width='14' height='14' fill='currentColor' aria-hidden className='shrink-0'>
            <path d='M7 10l5 5 5-5z' />
          </svg>
        </button>
      </div>

      {open && typeof document !== 'undefined' && createPortal(
        <>
          <button
            type='button'
            aria-label={t('common.close', 'Close')}
            onClick={() => setOpen(false)}
            className='fixed inset-0 z-[1080] cursor-default bg-black/45 backdrop-blur-[2px]'
          />
          <section
            role='dialog'
            aria-modal='true'
            aria-label={t('nav.selectChurchInFocus')}
            className='mi-origin-menu fixed inset-x-3 bottom-3 z-[1090] mx-auto max-h-[82dvh] max-w-lg overflow-y-auto rounded-[28px] border border-border bg-card p-5 shadow-2xl sm:inset-x-auto sm:top-1/2 sm:bottom-auto sm:left-1/2 sm:w-full sm:-translate-x-1/2 sm:-translate-y-1/2'
            style={{ paddingBottom: 'max(1.25rem, env(safe-area-inset-bottom))', transformOrigin: menuOrigin }}
          >
            <div className='mb-3 flex items-center justify-between gap-2'>
              <div>
                <h2 className='m-0 text-base font-bold text-foreground'>{t('nav.churchInFocus')}</h2>
                <p className='m-0 mt-0.5 text-xs text-muted-foreground'>
                  Choose the church & role you are acting under.
                </p>
              </div>
              <button
                type='button'
                onClick={() => setOpen(false)}
                aria-label={t('common.close', 'Close')}
                className='flex size-9 cursor-pointer items-center justify-center rounded-full border-0 bg-secondary text-lg text-muted-foreground hover:text-foreground'
              >
                ×
              </button>
            </div>

            <div className='grid grid-cols-2 gap-3'>
              {availableHats.map((hat) => (
                <ProfileRoleCard
                  key={hat.key}
                  name={hat.name}
                  level={hat.level}
                  roleText={hat.source === 'admin' ? t('nav.admin') : t('nav.leader')}
                  active={focusedHat?.key === hat.key}
                  onClick={() => {
                    setFocusedHat(hat)
                    setOpen(false)
                  }}
                />
              ))}

              {/* Browsing every role at once says nothing about one event. */}
              {!event && <ProfileRoleCard
                name={t('nav.allRoles', 'All Roles')}
                level='oversight'
                roleText='View'
                subtitle={t('nav.allRolesViewOnly')}
                active={focusedHat === null}
                onClick={() => {
                  setFocusedHat(null)
                  setOpen(false)
                }}
              />}
            </div>
          </section>
        </>,
        document.body,
      )}
    </>
  )
}

/** Label for the active hat — used by the home screen banner. */
export function useCurrentScopeLabel(): string {
  const { t } = useTranslation()
  const { focusedHat } = useChurchFocus()
  if (!focusedHat) return t('nav.allRoles')
  return focusedHat.name || cap(focusedHat.level ?? '')
}
