import type { ReactNode } from 'react'
import { Link } from 'react-router-dom'
import { cn } from '../../lib/utils'

export type ToneAccent = 'brand' | 'success' | 'warning' | 'destructive' | 'members' | 'churches' | 'arrivals' | 'maps' | 'muted'

const TONE_ICON_STYLES: Record<ToneAccent, string> = {
  brand: 'bg-primary/14 text-primary',
  success: 'bg-success/14 text-success',
  warning: 'bg-warning/14 text-warning',
  destructive: 'bg-destructive/14 text-destructive',
  members: 'bg-[hsl(var(--members)/0.14)] text-[hsl(var(--members))]',
  churches: 'bg-[hsl(var(--churches)/0.14)] text-[hsl(var(--churches))]',
  arrivals: 'bg-[hsl(var(--arrivals)/0.14)] text-[hsl(var(--arrivals))]',
  maps: 'bg-[hsl(var(--maps)/0.14)] text-[hsl(var(--maps))]',
  muted: 'bg-secondary text-muted-foreground',
}

const TONE_BORDER_STYLES: Record<ToneAccent, string> = {
  brand: 'border-primary/35',
  success: 'border-success/35',
  warning: 'border-warning/35',
  destructive: 'border-destructive/35',
  members: 'border-[hsl(var(--members)/0.35)]',
  churches: 'border-[hsl(var(--churches)/0.35)]',
  arrivals: 'border-[hsl(var(--arrivals)/0.35)]',
  maps: 'border-[hsl(var(--maps)/0.35)]',
  muted: 'border-border',
}

export function toneForLevel(level?: string | null): ToneAccent {
  switch (level) {
    case 'bacenta': return 'brand'
    case 'governorship': return 'members'
    case 'council': return 'maps'
    case 'stream': return 'churches'
    case 'campus': return 'arrivals'
    case 'oversight': return 'warning'
    case 'denomination': return 'success'
    default: return 'brand'
  }
}

interface SectionCardProps {
  title: string
  icon?: ReactNode
  tone?: ToneAccent
  right?: ReactNode
  children: ReactNode
  className?: string
  bodyClassName?: string
}

/** Poimen-inspired rounded SectionCard using Hineni semantic surfaces and tokens. */
export function SectionCard({
  title,
  icon,
  tone = 'brand',
  right,
  children,
  className,
  bodyClassName,
}: SectionCardProps) {
  return (
    <section
      className={cn(
        'overflow-hidden rounded-2xl border border-border/80 bg-card shadow-sm',
        className,
      )}
    >
      <div className='flex items-center justify-between gap-2 border-b border-border/70 px-4 py-3'>
        <div className='flex min-w-0 items-center gap-2'>
          {icon && (
            <span className={cn('flex size-6 shrink-0 items-center justify-center rounded-lg', TONE_ICON_STYLES[tone])}>
              {icon}
            </span>
          )}
          <h2 className='m-0 truncate text-xs font-bold uppercase tracking-wider text-muted-foreground'>
            {title}
          </h2>
        </div>
        {right && <div className='shrink-0'>{right}</div>}
      </div>
      <div className={cn('flex flex-col divide-y divide-border/50 p-2', bodyClassName)}>
        {children}
      </div>
    </section>
  )
}

interface TrailingBadgeProps {
  count?: number | string
  label?: string
  tone?: ToneAccent
}

export function TrailingBadge({ count, label, tone = 'muted' }: TrailingBadgeProps) {
  const display = label ?? String(count ?? 0)
  return (
    <span
      className={cn(
        'tnum inline-flex min-w-7 items-center justify-center rounded-full px-2.5 py-0.5 text-xs font-bold',
        TONE_ICON_STYLES[tone],
      )}
    >
      {display}
    </span>
  )
}

interface ActionTileProps {
  title: string
  subtitle?: string
  icon: ReactNode
  tone?: ToneAccent
  trailing?: ReactNode
  to?: string
  onClick?: () => void
  className?: string
  showChevron?: boolean
}

/** Tactile Poimen-style ActionTile row with rounded-square icon badge and optional badge/chevron. */
export function ActionTile({
  title,
  subtitle,
  icon,
  tone = 'brand',
  trailing,
  to,
  onClick,
  className,
  showChevron = true,
}: ActionTileProps) {
  const inner = (
    <div className='flex w-full items-center gap-3 px-2.5 py-2.5'>
      <div className={cn('flex size-10 shrink-0 items-center justify-center rounded-xl', TONE_ICON_STYLES[tone])}>
        {icon}
      </div>
      <div className='min-w-0 flex-1 text-left'>
        <p className='m-0 truncate text-[15px] font-semibold leading-snug text-foreground'>{title}</p>
        {subtitle && (
          <p className='m-0 mt-0.5 truncate text-xs text-muted-foreground'>{subtitle}</p>
        )}
      </div>
      {trailing && <div className='shrink-0'>{trailing}</div>}
      {showChevron && (
        <svg viewBox='0 0 24 24' width='16' height='16' fill='currentColor' aria-hidden className='shrink-0 text-muted-foreground/70'>
          <path d='M9.29 6.71a1 1 0 0 0 0 1.41L13.17 12l-3.88 3.88a1 1 0 1 0 1.42 1.41l4.59-4.59a1 1 0 0 0 0-1.41L10.71 6.7a1 1 0 0 0-1.42.01z' />
        </svg>
      )}
    </div>
  )

  const sharedClass = cn(
    'flex w-full items-center rounded-xl text-left no-underline transition-colors hover:bg-secondary/60 active:scale-[0.99]',
    className,
  )

  if (to) {
    return (
      <Link to={to} viewTransition className={sharedClass}>
        {inner}
      </Link>
    )
  }

  return (
    <button type='button' onClick={onClick} className={cn(sharedClass, 'cursor-pointer border-0 bg-transparent p-0')}>
      {inner}
    </button>
  )
}

interface ProfileRoleCardProps {
  name: string
  level: string
  roleText: string
  active?: boolean
  onClick: () => void
  subtitle?: string
}

/** Visual role-picker card modeled on Poimen ProfileCard using Hineni colors. */
export function ProfileRoleCard({
  name,
  level,
  roleText,
  active = false,
  onClick,
  subtitle,
}: ProfileRoleCardProps) {
  const tone = toneForLevel(level)
  const initials = (name || level).trim().slice(0, 2).toUpperCase()
  return (
    <button
      type='button'
      onClick={onClick}
      className={cn(
        'relative flex w-full cursor-pointer flex-col items-center justify-center gap-2 rounded-2xl border bg-card p-3.5 text-center transition-all hover:bg-secondary/40 active:scale-[0.98]',
        active ? 'border-primary ring-2 ring-primary/25 shadow-sm' : TONE_BORDER_STYLES[tone],
      )}
    >
      {active && (
        <span
          aria-hidden
          className='absolute top-2.5 right-2.5 flex size-5 items-center justify-center rounded-full bg-primary text-primary-foreground'
        >
          <svg viewBox='0 0 24 24' width='12' height='12' fill='currentColor'>
            <path d='M9 16.17 4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z' />
          </svg>
        </span>
      )}
      <div className={cn('flex size-12 items-center justify-center rounded-full text-sm font-bold', TONE_ICON_STYLES[tone])}>
        {initials}
      </div>
      <div className='min-w-0 w-full'>
        <p className='m-0 truncate text-sm font-bold text-foreground'>{name}</p>
        <p className='m-0 mt-0.5 truncate text-[11px] font-semibold uppercase tracking-wider text-muted-foreground'>
          {subtitle ?? `${level} · ${roleText}`}
        </p>
      </div>
    </button>
  )
}
