import { useCallback, useLayoutEffect, useRef, useState } from 'react'
import { createPortal } from 'react-dom'
import { Link, useLocation, useNavigate } from 'react-router-dom'
import { useTranslation } from 'react-i18next'
import { useTheme } from '../hooks/useTheme'
import { cn } from '../lib/utils'
import { canCreateMeetings, logout } from '../utils/auth'
import { vibrate } from '../utils/haptics'
import type { AppUser } from '../types/app'

const ICONS = {
  home: 'M10 20v-6h4v6h5v-8h3L12 3 2 12h3v8z',
  events: 'M19 4h-1V2h-2v2H8V2H6v2H5a3 3 0 0 0-3 3v12a3 3 0 0 0 3 3h14a3 3 0 0 0 3-3V7a3 3 0 0 0-3-3zm1 15a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1v-8h16v8zM4 9V7a1 1 0 0 1 1-1h1v2h2V6h8v2h2V6h1a1 1 0 0 1 1 1v2H4z',
  admin: 'M12 1 3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4zm0 10.99h7c-.53 4.12-3.28 7.79-7 8.94V12H5V6.3l7-3.11v8.8z',
  profile: 'M12 12a4.8 4.8 0 1 0 0-9.6 4.8 4.8 0 0 0 0 9.6zm0 2.4c-3.2 0-9.6 1.6-9.6 4.8v2.4h19.2v-2.4c0-3.2-6.4-4.8-9.6-4.8z',
  signout: 'M17 7l-1.4 1.4 2.6 2.6H10v2h8.2l-2.6 2.6L17 17l5-5-5-5zM4 5h8V3H4a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h8v-2H4V5z',
  theme: 'M12 3a9 9 0 1 0 9 9 7 7 0 0 1-9-9z',
}

type NavItem = {
  labelKey: string
  fallback: string
  to: string
  icon: string
  matches?: (pathname: string) => boolean
}

function itemsFor(user?: AppUser | null): NavItem[] {
  const showAdmin = Boolean(canCreateMeetings(user) || user?.isAdmin || user?.isSuperAdmin)
  const items: NavItem[] = [
    {
      labelKey: 'nav.home',
      fallback: 'Home',
      to: '/home',
      icon: ICONS.home,
    },
    {
      labelKey: 'nav.events',
      fallback: 'Events',
      to: '/app/events',
      icon: ICONS.events,
      matches: (path) =>
        path.startsWith('/app/events') ||
        path === '/events' ||
        /^\/events\/.+/.test(path) ||
        path.startsWith('/checkin'),
    },
  ]

  if (showAdmin) {
    items.push({
      labelKey: 'nav.admin',
      fallback: 'Admin',
      to: '/admin',
      icon: ICONS.admin,
      matches: (path) => path.startsWith('/admin'),
    })
  }

  items.push({
    labelKey: 'nav.profile',
    fallback: 'Profile',
    to: '/profile',
    icon: ICONS.profile,
  })

  return items
}

function isItemActive(item: NavItem, pathname: string) {
  if (item.matches) return item.matches(pathname)
  return pathname === item.to || (item.to !== '/home' && pathname.startsWith(`${item.to}/`))
}

function NavIcon({ path, className }: { path: string; className?: string }) {
  return (
    <svg viewBox='0 0 24 24' width='20' height='20' fill='currentColor' aria-hidden className={className}>
      <path d={path} />
    </svg>
  )
}

export default function NavDrawer({ user }: { user?: AppUser | null }) {
  const { t } = useTranslation()
  const { pathname } = useLocation()
  const navigate = useNavigate()
  const items = itemsFor(user)
  const { label: themeLabel, toggle: toggleTheme } = useTheme()
  const barRef = useRef<HTMLDivElement>(null)
  const itemRefs = useRef<Record<string, HTMLAnchorElement | null>>({})
  const [pill, setPill] = useState<{ left: number; width: number; ready: boolean }>({
    left: 0,
    width: 0,
    ready: false,
  })

  const activeItem = items.find((item) => isItemActive(item, pathname))

  // The item itself is rebuilt on every render; depending on it re-measured forever.
  const activeTo = activeItem?.to
  const measurePill = useCallback(() => {
    const el = activeTo ? itemRefs.current[activeTo] : null
    if (!el) return
    const { offsetLeft: left, offsetWidth: width } = el
    setPill((was) => (was.ready && was.left === left && was.width === width ? was : { left, width, ready: true }))
  }, [activeTo])

  useLayoutEffect(() => {
    measurePill()
    if (typeof ResizeObserver === 'undefined' || !barRef.current) return
    const ro = new ResizeObserver(measurePill)
    ro.observe(barRef.current)
    return () => ro.disconnect()
  }, [measurePill, items.length])

  function signOut() {
    logout()
    navigate('/', { replace: true })
  }

  // Portal to body so `position: fixed` always uses the viewport cleanly.
  return createPortal(
    <>
      {/* Desktop rail / sidebar (matches the exact 4-tab structure on mobile) */}
      <aside
        aria-label={t('nav.primaryNav')}
        className='fixed inset-y-0 left-0 z-40 hidden w-[84px] flex-col items-center border-r border-border bg-card px-2 py-5 lg:flex xl:w-60 xl:items-stretch xl:px-4'
      >
        <Link to='/home' aria-label={t('nav.hineniHome')} className='mb-8 flex items-center justify-center gap-3 rounded-xl no-underline transition-transform active:scale-[0.97] xl:justify-start'>
          <img src='/app-icon.svg' alt='' width={36} height={36} className='rounded-xl' />
          <span className='hidden xl:block'>
            <span className='block text-sm font-bold text-foreground'>{t('brand.name')}</span>
            <span className='block text-[11px] font-semibold uppercase tracking-wider text-primary'>{t('brand.checkIn')}</span>
          </span>
        </Link>

        <nav className='flex flex-col items-center gap-1.5 xl:items-stretch'>
          {items.map((item) => {
            const label = t(item.labelKey, item.fallback)
            const active = isItemActive(item, pathname)
            return (
              <Link
                key={item.to}
                to={item.to}
                aria-current={active ? 'page' : undefined}
                aria-label={label}
                title={label}
                className={cn(
                  'flex w-16 flex-col items-center gap-1 rounded-xl px-1 py-2.5 text-[11px] font-medium no-underline transition-colors active:scale-[0.97] xl:w-full xl:flex-row xl:gap-3 xl:px-3 xl:text-sm',
                  active
                    ? 'bg-primary/12 text-primary font-semibold'
                    : 'text-muted-foreground hover:bg-secondary hover:text-foreground',
                )}
              >
                <NavIcon path={item.icon} />
                <span>{label}</span>
              </Link>
            )
          })}
        </nav>

        <div className='mt-auto flex w-full flex-col items-center gap-1 xl:items-stretch'>
          <button
            type='button'
            onClick={toggleTheme}
            aria-label={t('nav.theme')}
            title={`${t('nav.theme')}: ${themeLabel}`}
            className='flex size-11 cursor-pointer items-center justify-center gap-3 rounded-full text-muted-foreground transition-colors hover:bg-secondary hover:text-foreground active:scale-[0.97] xl:w-full xl:justify-start xl:rounded-xl xl:px-3'
          >
            <NavIcon path={ICONS.theme} />
            <span className='hidden text-sm font-medium xl:inline'>{t('nav.theme')}</span>
            <span className='ml-auto hidden text-xs text-muted-foreground xl:inline'>{themeLabel}</span>
          </button>

          <button
            type='button'
            onClick={signOut}
            aria-label={t('nav.logOut')}
            title={t('nav.logOut')}
            className='flex size-11 cursor-pointer items-center justify-center gap-3 rounded-full text-muted-foreground transition-colors hover:bg-destructive/10 hover:text-destructive active:scale-[0.97] xl:w-full xl:justify-start xl:rounded-xl xl:px-3'
          >
            <NavIcon path={ICONS.signout} />
            <span className='hidden text-sm font-medium xl:inline'>{t('nav.logOut')}</span>
          </button>
        </div>
      </aside>

      {/* Poimen-inspired persistent rounded-top bottom navigation bar (Web mobile + Capacitor Android) */}
      <nav
        aria-label={t('nav.primaryNav')}
        className='fixed inset-x-0 bottom-0 z-[1030] lg:hidden'
      >
        <div
          ref={barRef}
          className='relative mx-auto flex max-w-xl items-center justify-around rounded-t-2xl border-t border-border/80 bg-card/95 px-2 pt-1.5 shadow-[0_-8px_28px_-12px_rgba(15,23,42,0.22)] backdrop-blur-xl'
          style={{ paddingBottom: 'max(0.5rem, env(safe-area-inset-bottom))' }}
        >
          {pill.ready && pill.width > 0 && activeItem && (
            <span
              aria-hidden
              className='pointer-events-none absolute top-1.5 left-0 h-12 rounded-xl bg-primary/12 transition-[transform,width] duration-250 ease-[cubic-bezier(0.23,1,0.32,1)]'
              style={{
                width: `${pill.width}px`,
                transform: `translate3d(${pill.left}px, 0, 0)`,
              }}
            />
          )}
          {items.map((item) => {
            const label = t(item.labelKey, item.fallback)
            const active = isItemActive(item, pathname)
            return (
              <Link
                key={item.to}
                ref={(el) => { itemRefs.current[item.to] = el }}
                to={item.to}
                aria-current={active ? 'page' : undefined}
                onClick={() => {
                  if (!active) vibrate(8)
                }}
                className={cn(
                  'relative z-10 flex min-h-12 min-w-0 flex-1 touch-manipulation flex-col items-center justify-center gap-1 rounded-xl px-2 py-1.5 text-[11px] no-underline transition-colors active:scale-[0.97]',
                  active
                    ? 'font-semibold text-primary'
                    : 'font-medium text-muted-foreground hover:text-foreground',
                )}
              >
                <span
                  aria-hidden
                  className={cn(
                    'flex h-7 w-12 items-center justify-center rounded-full transition-colors',
                    active ? 'text-primary' : 'bg-transparent',
                  )}
                >
                  <NavIcon path={item.icon} />
                </span>
                <span className='leading-none truncate'>{label}</span>
              </Link>
            )
          })}
        </div>
      </nav>
    </>,
    document.body,
  )
}
