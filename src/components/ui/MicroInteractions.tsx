import {
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type ButtonHTMLAttributes,
  type CSSProperties,
  type ReactNode,
} from 'react'
import { cn } from '../../lib/utils'
import { vibrate as vibrateLight, vibrateSuccess } from '../../utils/haptics'

function prefersReducedMotion(): boolean {
  if (typeof window === 'undefined' || !window.matchMedia) return false
  return window.matchMedia('(prefers-reduced-motion: reduce)').matches
}

// ---------------------------------------------------------------------------
// 1. Toggle Squash
// ---------------------------------------------------------------------------

export interface SquashToggleProps {
  checked: boolean
  onChange: (next: boolean) => void
  label?: ReactNode
  description?: ReactNode
  disabled?: boolean
  className?: string
}

/**
 * Elastic switch whose thumb stretches horizontally (squash & stretch) during
 * state transitions and press-down before snapping cleanly into rest.
 */
export function SquashToggle({
  checked,
  onChange,
  label,
  description,
  disabled = false,
  className,
}: SquashToggleProps) {
  const [squashing, setSquashing] = useState(false)
  const timerRef = useRef<number | null>(null)

  useEffect(() => () => {
    if (timerRef.current) window.clearTimeout(timerRef.current)
  }, [])

  function trigger() {
    if (disabled) return
    vibrateLight()
    if (!prefersReducedMotion()) {
      setSquashing(false)
      requestAnimationFrame(() => {
        setSquashing(true)
        if (timerRef.current) window.clearTimeout(timerRef.current)
        timerRef.current = window.setTimeout(() => setSquashing(false), 270)
      })
    }
    onChange(!checked)
  }

  return (
    <button
      type='button'
      role='switch'
      aria-checked={checked}
      disabled={disabled}
      onClick={trigger}
      className={cn(
        'group flex w-full cursor-pointer items-center justify-between gap-3 rounded-xl border px-3.5 py-2.5 text-left transition-colors active:scale-[0.99] disabled:cursor-not-allowed disabled:opacity-50',
        checked ? 'border-primary/40 bg-primary/8' : 'border-border bg-secondary/70',
        className,
      )}
    >
      {(label || description) && (
        <span className='min-w-0 flex-1'>
          {label && <span className='block text-sm font-semibold text-foreground'>{label}</span>}
          {description && <span className='mt-0.5 block text-xs text-muted-foreground'>{description}</span>}
        </span>
      )}
      <span
        aria-hidden
        className={cn(
          'relative inline-flex h-6 w-11 shrink-0 items-center rounded-full p-0.5 transition-colors duration-200',
          checked ? 'bg-primary' : 'bg-border',
        )}
      >
        <span
          className={cn(
            'block size-5 rounded-full bg-white shadow-sm transition-transform duration-200 ease-[cubic-bezier(0.23,1,0.32,1)] group-active:scale-x-125 group-active:scale-y-90',
            checked ? 'translate-x-5' : 'translate-x-0',
            squashing && 'mi-toggle-thumb--squash',
          )}
        />
      </span>
    </button>
  )
}

// ---------------------------------------------------------------------------
// 2. Hold to Confirm
// ---------------------------------------------------------------------------

export interface HoldToConfirmButtonProps {
  label: string
  holdingLabel?: string
  onConfirm: () => void
  durationMs?: number
  disabled?: boolean
  tone?: 'destructive' | 'primary'
  className?: string
  icon?: ReactNode
}

/**
 * Press-and-hold confirmation control for destructive / high-stakes actions.
 * Renders a GPU `scaleX` progress bar across the pill while held and fires
 * haptic feedback + `onConfirm` only after the full hold duration completes.
 */
export function HoldToConfirmButton({
  label,
  holdingLabel,
  onConfirm,
  durationMs = 850,
  disabled = false,
  tone = 'destructive',
  className,
  icon,
}: HoldToConfirmButtonProps) {
  const [holding, setHolding] = useState(false)
  const [progress, setProgress] = useState(0)
  const rafRef = useRef<number | null>(null)
  const startRef = useRef<number>(0)
  const completedRef = useRef(false)

  const cancelHold = useCallback(() => {
    if (rafRef.current != null) cancelAnimationFrame(rafRef.current)
    rafRef.current = null
    setHolding(false)
    setProgress(0)
  }, [])

  useEffect(() => () => {
    if (rafRef.current != null) cancelAnimationFrame(rafRef.current)
  }, [])

  function beginHold() {
    if (disabled) return
    completedRef.current = false
    setHolding(true)
    vibrateLight()

    if (prefersReducedMotion()) {
      completedRef.current = true
      setProgress(1)
      vibrateSuccess()
      onConfirm()
      setTimeout(cancelHold, 120)
      return
    }

    startRef.current = performance.now()
    const tick = (now: number) => {
      const elapsed = now - startRef.current
      const pct = Math.min(1, elapsed / durationMs)
      setProgress(pct)
      if (pct >= 1) {
        if (!completedRef.current) {
          completedRef.current = true
          vibrateSuccess()
          onConfirm()
        }
        cancelHold()
        return
      }
      rafRef.current = requestAnimationFrame(tick)
    }
    rafRef.current = requestAnimationFrame(tick)
  }

  const isDestructive = tone === 'destructive'

  return (
    <button
      type='button'
      disabled={disabled}
      onPointerDown={(e) => {
        if (e.button !== 0 && e.pointerType === 'mouse') return
        e.currentTarget.setPointerCapture?.(e.pointerId)
        beginHold()
      }}
      onPointerUp={cancelHold}
      onPointerCancel={cancelHold}
      onPointerLeave={cancelHold}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault()
          if (!holding) beginHold()
        }
      }}
      onKeyUp={cancelHold}
      className={cn(
        'relative inline-flex min-h-11 select-none items-center justify-center overflow-hidden rounded-xl border px-4 py-2.5 text-sm font-semibold transition-transform duration-150 ease-[cubic-bezier(0.23,1,0.32,1)] disabled:cursor-not-allowed disabled:opacity-50',
        holding ? 'scale-[0.98]' : 'scale-100',
        isDestructive
          ? 'border-destructive/35 bg-destructive/12 text-destructive'
          : 'border-primary/35 bg-primary/12 text-primary',
        className,
      )}
    >
      <span
        aria-hidden
        className={cn(
          'pointer-events-none absolute inset-0 origin-left transition-none',
          isDestructive ? 'bg-destructive/25' : 'bg-primary/25',
        )}
        style={{ transform: `scaleX(${progress})` }}
      />
      <span className='relative z-10 flex items-center gap-2'>
        {icon}
        <span>{holding && holdingLabel ? holdingLabel : label}</span>
      </span>
    </button>
  )
}

// ---------------------------------------------------------------------------
// 3. Magnetic Button
// ---------------------------------------------------------------------------

export interface MagneticButtonProps extends ButtonHTMLAttributes<HTMLButtonElement> {
  children: ReactNode
  strength?: number
  asWrapper?: boolean
}

/**
 * Tactile spring button with pointer-following magnetic pull (capped to a
 * subtle 6px radius on fine pointers) and crisp scale feedback on touch.
 */
export function MagneticButton({
  children,
  strength = 6,
  className,
  style,
  disabled,
  onClick,
  ...rest
}: MagneticButtonProps) {
  const [offset, setOffset] = useState({ x: 0, y: 0 })
  const canHoverRef = useRef(false)

  useEffect(() => {
    canHoverRef.current = typeof window !== 'undefined' && window.matchMedia?.('(hover: hover) and (pointer: fine)').matches
  }, [])

  function handleMove(e: React.PointerEvent<HTMLButtonElement>) {
    if (disabled || !canHoverRef.current || prefersReducedMotion()) return
    const rect = e.currentTarget.getBoundingClientRect()
    const relX = (e.clientX - (rect.left + rect.width / 2)) / Math.max(1, rect.width / 2)
    const relY = (e.clientY - (rect.top + rect.height / 2)) / Math.max(1, rect.height / 2)
    setOffset({
      x: Math.max(-strength, Math.min(strength, relX * strength)),
      y: Math.max(-strength, Math.min(strength, relY * strength)),
    })
  }

  function handleLeave() {
    if (offset.x !== 0 || offset.y !== 0) setOffset({ x: 0, y: 0 })
  }

  return (
    <button
      disabled={disabled}
      onPointerMove={handleMove}
      onPointerLeave={handleLeave}
      onClick={(e) => {
        if (!disabled) vibrateLight()
        onClick?.(e)
      }}
      style={{
        ...style,
        transform: `translate3d(${offset.x.toFixed(2)}px, ${offset.y.toFixed(2)}px, 0)`,
      }}
      className={cn(
        'transition-transform duration-200 ease-[cubic-bezier(0.23,1,0.32,1)] active:scale-[0.96]',
        className,
      )}
      {...rest}
    >
      {children}
    </button>
  )
}

// ---------------------------------------------------------------------------
// 4. Tab Pill Glide
// ---------------------------------------------------------------------------

export interface TabPillOption<T extends string> {
  value: T
  label: ReactNode
}

export interface TabPillGlideProps<T extends string> {
  options: readonly TabPillOption<T>[]
  value: T
  onChange: (next: T) => void
  className?: string
  ariaLabel?: string
  size?: 'sm' | 'md'
}

/**
 * Segmented control with a spring-gliding background pill tracked to the
 * active tab's measured width & x-offset.
 */
export function TabPillGlide<T extends string>({
  options,
  value,
  onChange,
  className,
  ariaLabel,
  size = 'md',
}: TabPillGlideProps<T>) {
  const containerRef = useRef<HTMLDivElement>(null)
  const itemRefs = useRef<Record<string, HTMLButtonElement | null>>({})
  const [pill, setPill] = useState<{ left: number; width: number; ready: boolean }>({
    left: 0,
    width: 0,
    ready: false,
  })

  const measure = useCallback(() => {
    const activeEl = itemRefs.current[value]
    const container = containerRef.current
    if (!activeEl || !container) return
    setPill({
      left: activeEl.offsetLeft,
      width: activeEl.offsetWidth,
      ready: true,
    })
  }, [value])

  useLayoutEffect(() => {
    measure()
    if (typeof ResizeObserver === 'undefined' || !containerRef.current) return
    const ro = new ResizeObserver(measure)
    ro.observe(containerRef.current)
    return () => ro.disconnect()
  }, [measure, options.length])

  return (
    <div
      ref={containerRef}
      role='tablist'
      aria-label={ariaLabel}
      className={cn(
        'relative flex items-center gap-1 rounded-xl bg-secondary p-1',
        className,
      )}
    >
      {pill.ready && pill.width > 0 && (
        <span
          aria-hidden
          className='pointer-events-none absolute top-1 bottom-1 left-0 rounded-[10px] bg-card shadow-sm transition-[transform,width] duration-250 ease-[cubic-bezier(0.23,1,0.32,1)]'
          style={{
            width: `${pill.width}px`,
            transform: `translate3d(${pill.left}px, 0, 0)`,
          }}
        />
      )}
      {options.map((opt) => {
        const active = opt.value === value
        return (
          <button
            key={opt.value}
            ref={(el) => { itemRefs.current[opt.value] = el }}
            type='button'
            role='tab'
            aria-selected={active}
            onClick={() => {
              if (opt.value !== value) vibrateLight()
              onChange(opt.value)
            }}
            className={cn(
              'relative z-10 flex-1 cursor-pointer rounded-[10px] border-0 bg-transparent px-3 font-semibold transition-colors duration-200 active:scale-[0.97]',
              size === 'sm' ? 'min-h-8 py-1 text-xs' : 'min-h-10 py-2 text-[13px]',
              active ? 'text-primary' : 'text-muted-foreground hover:text-foreground',
            )}
          >
            {opt.label}
          </button>
        )
      })}
    </div>
  )
}

// ---------------------------------------------------------------------------
// 5. Skeleton Handoff
// ---------------------------------------------------------------------------

export interface SkeletonHandoffProps {
  loading: boolean
  skeleton: ReactNode
  children: ReactNode
  className?: string
}

/**
 * Transitions smoothly from matching skeleton geometry to live UI with opacity,
 * subtle scale, and micro-blur handoff when loading finishes.
 */
export function SkeletonHandoff({
  loading,
  skeleton,
  children,
  className,
}: SkeletonHandoffProps) {
  if (loading) {
    return <div className={className} aria-busy='true'>{skeleton}</div>
  }
  return <div className={cn('mi-skeleton-handoff', className)}>{children}</div>
}

export function EventCardSkeletonList({ count = 3 }: { count?: number }) {
  return (
    <div className='flex flex-col gap-3' aria-hidden='true'>
      {Array.from({ length: count }, (_, i) => (
        <div key={i} className='rounded-2xl border border-border/60 bg-card p-4 shadow-sm'>
          <div className='flex items-center justify-between gap-3'>
            <div className='flex-1 space-y-2'>
              <div className='h-4 w-3/5 animate-pulse rounded-md bg-muted' />
              <div className='h-3 w-2/5 animate-pulse rounded-md bg-muted' />
            </div>
            <div className='h-6 w-16 animate-pulse rounded-full bg-muted' />
          </div>
        </div>
      ))}
    </div>
  )
}

// ---------------------------------------------------------------------------
// 6. Button to Progress
// ---------------------------------------------------------------------------

export interface ProgressMorphButtonProps extends ButtonHTMLAttributes<HTMLButtonElement> {
  status: 'idle' | 'loading' | 'success'
  idleLabel: ReactNode
  loadingLabel?: ReactNode
  successLabel?: ReactNode
}

/**
 * Submit button that smoothly morphs into a compact progress pill while
 * running and locks to an emerald checkmark confirmation state on success.
 */
export function ProgressMorphButton({
  status,
  idleLabel,
  loadingLabel = 'Working…',
  successLabel = 'Done',
  disabled,
  className,
  ...rest
}: ProgressMorphButtonProps) {
  const isLoading = status === 'loading'
  const isSuccess = status === 'success'

  return (
    <div className='flex w-full justify-center'>
      <button
        disabled={disabled || isLoading}
        className={cn(
          'inline-flex min-h-12 cursor-pointer items-center justify-center gap-2 border-0 font-semibold text-primary-foreground shadow-sm transition-all duration-300 ease-[cubic-bezier(0.23,1,0.32,1)] active:scale-[0.97] disabled:cursor-not-allowed disabled:opacity-60',
          isSuccess
            ? 'w-52 rounded-full bg-success px-6 text-white'
            : isLoading
              ? 'w-44 rounded-full bg-primary/90 px-5'
              : 'w-full rounded-xl bg-primary px-5',
          className,
        )}
        {...rest}
      >
        {isLoading && (
          <span
            aria-hidden
            className='inline-block size-4 animate-spin rounded-full border-2 border-white/35 border-t-white'
          />
        )}
        {isSuccess && (
          <svg viewBox='0 0 24 24' width='18' height='18' fill='none' stroke='currentColor' strokeWidth='2.5' strokeLinecap='round' strokeLinejoin='round' aria-hidden>
            <path d='M20 6 9 17l-5-5' />
          </svg>
        )}
        <span className='truncate text-sm'>
          {isSuccess ? successLabel : isLoading ? loadingLabel : idleLabel}
        </span>
      </button>
    </div>
  )
}

// ---------------------------------------------------------------------------
// 7. Origin-Aware Menu
// ---------------------------------------------------------------------------

export interface OriginAwareMenuProps {
  open: boolean
  align?: 'start' | 'end'
  side?: 'top' | 'bottom'
  origin?: string
  id?: string
  role?: string
  ariaLabel?: string
  className?: string
  children: ReactNode
}

/**
 * Anchored popover/menu container that scales & fades directly out of the
 * trigger corner rather than popping out of nowhere.
 */
export function OriginAwareMenu({
  open,
  align = 'end',
  side = 'bottom',
  origin,
  id,
  role = 'menu',
  ariaLabel,
  className,
  children,
}: OriginAwareMenuProps) {
  if (!open) return null
  const computedOrigin = origin ?? `${side === 'bottom' ? 'top' : 'bottom'} ${align === 'end' ? 'right' : 'left'}`
  return (
    <div
      id={id}
      role={role}
      aria-label={ariaLabel}
      style={{ transformOrigin: computedOrigin }}
      className={cn(
        'mi-origin-menu absolute z-[1090] rounded-2xl border border-border bg-card p-2 shadow-lg',
        side === 'bottom' ? 'top-full mt-2' : 'bottom-full mb-2',
        align === 'end' ? 'right-0' : 'left-0',
        className,
      )}
    >
      {children}
    </div>
  )
}

// ---------------------------------------------------------------------------
// 8. Search Expand
// ---------------------------------------------------------------------------

export interface SearchExpandFieldProps {
  value: string
  onChange: (next: string) => void
  placeholder?: string
  collapsedLabel?: string
  ariaLabel?: string
  defaultExpanded?: boolean
  className?: string
}

/**
 * Compact search pill that expands smoothly into an auto-focused input and
 * collapses back when cleared & blurred.
 */
export function SearchExpandField({
  value,
  onChange,
  placeholder = 'Search…',
  collapsedLabel = 'Search',
  ariaLabel = 'Search',
  defaultExpanded = false,
  className,
}: SearchExpandFieldProps) {
  const [expanded, setExpanded] = useState(() => defaultExpanded || value.length > 0)
  const inputRef = useRef<HTMLInputElement>(null)
  const inputId = useId()

  useEffect(() => {
    if (value.length > 0 && !expanded) setExpanded(true)
  }, [value, expanded])

  function expand() {
    vibrateLight()
    setExpanded(true)
    requestAnimationFrame(() => inputRef.current?.focus())
  }

  function handleClear() {
    onChange('')
    requestAnimationFrame(() => inputRef.current?.focus())
  }

  return (
    <div
      className={cn(
        'flex items-center overflow-hidden rounded-xl border border-border bg-card shadow-xs transition-[width,max-width,border-color,box-shadow] duration-250 ease-[cubic-bezier(0.23,1,0.32,1)]',
        expanded ? 'w-full border-primary/50 ring-2 ring-primary/12' : 'w-32 cursor-pointer hover:border-primary/40',
        className,
      )}
    >
      {!expanded ? (
        <button
          type='button'
          onClick={expand}
          aria-label={ariaLabel}
          className='flex h-10 w-full cursor-pointer items-center gap-2 border-0 bg-transparent px-3 text-xs font-semibold text-muted-foreground'
        >
          <svg viewBox='0 0 24 24' width='15' height='15' fill='currentColor' aria-hidden className='shrink-0 text-primary'>
            <path d='M15.5 14h-.79l-.28-.27a6 6 0 1 0-.71.71l.27.28v.79L20 21.5 21.5 20l-6-6zm-5.5 0a4 4 0 1 1 0-8 4 4 0 0 1 0 8z' />
          </svg>
          <span className='truncate'>{collapsedLabel}</span>
        </button>
      ) : (
        <div className='flex h-10 w-full items-center gap-2 px-3'>
          <label htmlFor={inputId} className='sr-only'>{ariaLabel}</label>
          <svg viewBox='0 0 24 24' width='15' height='15' fill='currentColor' aria-hidden className='shrink-0 text-primary'>
            <path d='M15.5 14h-.79l-.28-.27a6 6 0 1 0-.71.71l.27.28v.79L20 21.5 21.5 20l-6-6zm-5.5 0a4 4 0 1 1 0-8 4 4 0 0 1 0 8z' />
          </svg>
          <input
            ref={inputRef}
            id={inputId}
            type='search'
            enterKeyHint='search'
            autoCapitalize='none'
            autoCorrect='off'
            onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); e.currentTarget.blur() } }}
            value={value}
            onChange={(e) => onChange(e.target.value)}
            onBlur={() => {
              if (!defaultExpanded && !value.trim()) setExpanded(false)
            }}
            placeholder={placeholder}
            aria-label={ariaLabel}
            className='min-w-0 flex-1 border-0 bg-transparent text-sm text-foreground outline-none placeholder:text-muted-foreground'
          />
          {value && (
            <button
              type='button'
              onClick={handleClear}
              aria-label='Clear search'
              className='flex size-6 shrink-0 cursor-pointer items-center justify-center rounded-full border-0 bg-secondary text-xs font-bold text-muted-foreground hover:text-foreground'
            >
              ×
            </button>
          )}
        </div>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------------
// 9. Velocity Tilt
// ---------------------------------------------------------------------------

type VelocityListener = (deg: number) => void
const velocityListeners = new Set<VelocityListener>()
let scrollWatcherAttached = false
let lastScrollY = 0
let lastScrollTime = 0
let resetTimer: number | null = null
let rafId: number | null = null

function broadcastVelocity(deg: number) {
  for (const fn of velocityListeners) fn(deg)
}

function attachGlobalScrollWatcher() {
  if (scrollWatcherAttached || typeof window === 'undefined') return
  scrollWatcherAttached = true
  lastScrollY = window.scrollY || 0
  lastScrollTime = performance.now()

  const onScroll = () => {
    if (prefersReducedMotion()) return
    if (rafId != null) return
    rafId = requestAnimationFrame(() => {
      rafId = null
      const now = performance.now()
      const y = window.scrollY || 0
      const dt = Math.max(8, now - lastScrollTime)
      const vy = (y - lastScrollY) / dt // px per ms
      lastScrollY = y
      lastScrollTime = now

      const clampedDeg = Math.max(-4, Math.min(4, vy * 2.1))
      broadcastVelocity(clampedDeg)

      if (resetTimer) window.clearTimeout(resetTimer)
      resetTimer = window.setTimeout(() => broadcastVelocity(0), 120)
    })
  }

  window.addEventListener('scroll', onScroll, { passive: true })
}

export interface VelocityTiltCardProps {
  children: ReactNode
  className?: string
  style?: CSSProperties
}

/**
 * Applies a subtle, clamped (±4deg) 3D X-axis perspective tilt proportional to
 * active scroll velocity and snaps smoothly back to 0deg at rest.
 */
export function VelocityTiltCard({ children, className, style }: VelocityTiltCardProps) {
  const [tiltDeg, setTiltDeg] = useState(0)

  useEffect(() => {
    if (prefersReducedMotion()) return
    attachGlobalScrollWatcher()
    const listener: VelocityListener = (deg) => setTiltDeg(deg)
    velocityListeners.add(listener)
    return () => {
      velocityListeners.delete(listener)
    }
  }, [])

  return (
    <div
      className={cn(
        'transition-transform duration-150 ease-[cubic-bezier(0.23,1,0.32,1)]',
        className,
      )}
      style={{
        ...style,
        transform: tiltDeg === 0
          ? 'perspective(900px) rotateX(0deg)'
          : `perspective(900px) rotateX(${tiltDeg.toFixed(2)}deg)`,
      }}
    >
      {children}
    </div>
  )
}

// ---------------------------------------------------------------------------
// 10. Liquid Heart + Favorite Events Hook
// ---------------------------------------------------------------------------

const FAVORITE_EVENTS_KEY = 'flc:favorite-events:v1'

export function useFavoriteEvents() {
  const [favoriteIds, setFavoriteIds] = useState<string[]>(() => {
    try {
      const raw = typeof localStorage !== 'undefined' ? localStorage.getItem(FAVORITE_EVENTS_KEY) : null
      const parsed = raw ? JSON.parse(raw) : []
      return Array.isArray(parsed) ? parsed.filter((x): x is string => typeof x === 'string') : []
    } catch {
      return []
    }
  })

  const toggleFavorite = useCallback((eventId: string) => {
    setFavoriteIds((prev) => {
      const set = new Set(prev)
      if (set.has(eventId)) set.delete(eventId)
      else set.add(eventId)
      const next = [...set]
      try {
        localStorage.setItem(FAVORITE_EVENTS_KEY, JSON.stringify(next))
      } catch { /* ignore */ }
      return next
    })
  }, [])

  const isFavorite = useCallback((eventId: string) => favoriteIds.includes(eventId), [favoriteIds])

  return { favoriteIds, isFavorite, toggleFavorite }
}

const DROPLET_ANGLES = [0, 60, 120, 180, 240, 300]

export interface LiquidHeartButtonProps {
  active: boolean
  onToggle: (e: React.MouseEvent<HTMLButtonElement>) => void
  ariaLabel?: string
  size?: 'sm' | 'md'
  className?: string
}

/**
 * Interactive favorite toggle with a liquid wave clip-path fill, elastic pop,
 * and 6 radiating pink micro-droplets on activation.
 */
export function LiquidHeartButton({
  active,
  onToggle,
  ariaLabel = 'Toggle favorite',
  size = 'md',
  className,
}: LiquidHeartButtonProps) {
  const clipId = useId()
  const [bursting, setBursting] = useState(false)
  const timerRef = useRef<number | null>(null)

  useEffect(() => () => {
    if (timerRef.current) window.clearTimeout(timerRef.current)
  }, [])

  function handleClick(e: React.MouseEvent<HTMLButtonElement>) {
    e.preventDefault()
    e.stopPropagation()
    vibrateLight()
    if (!active && !prefersReducedMotion()) {
      setBursting(false)
      requestAnimationFrame(() => {
        setBursting(true)
        if (timerRef.current) window.clearTimeout(timerRef.current)
        timerRef.current = window.setTimeout(() => setBursting(false), 480)
      })
    }
    onToggle(e)
  }

  const iconSize = size === 'sm' ? 15 : 18

  return (
    <button
      type='button'
      onClick={handleClick}
      aria-label={ariaLabel}
      aria-pressed={active}
      className={cn(
        'relative inline-flex cursor-pointer items-center justify-center rounded-full border-0 bg-transparent p-1.5 transition-transform duration-200 ease-[cubic-bezier(0.23,1,0.32,1)] active:scale-90',
        active ? 'scale-105 text-primary' : 'text-muted-foreground hover:text-primary/80',
        className,
      )}
    >
      {bursting && DROPLET_ANGLES.map((deg) => (
        <span
          key={deg}
          aria-hidden
          className='mi-heart-droplet pointer-events-none absolute top-1/2 left-1/2 size-1 rounded-full bg-primary'
          style={{ '--droplet-angle': `${deg}deg` } as CSSProperties}
        />
      ))}
      <svg
        viewBox='0 0 24 24'
        width={iconSize}
        height={iconSize}
        aria-hidden
        className={cn(
          'overflow-visible transition-transform duration-250 ease-[cubic-bezier(0.23,1,0.32,1)]',
          bursting && 'scale-125',
        )}
      >
        <defs>
          <clipPath id={clipId}>
            <path d='M12 21.35l-1.45-1.32C5.4 15.36 2 12.28 2 8.5 2 5.42 4.42 3 7.5 3c1.74 0 3.41.81 4.5 2.09C13.09 3.81 14.76 3 16.5 3 19.58 3 22 5.42 22 8.5c0 3.78-3.4 6.86-8.55 11.54L12 21.35z' />
          </clipPath>
        </defs>
        <g clipPath={`url(#${clipId})`}>
          <rect
            x='0'
            y='0'
            width='24'
            height='24'
            fill='currentColor'
            className='transition-transform duration-300 ease-[cubic-bezier(0.23,1,0.32,1)]'
            style={{
              transform: active ? 'translateY(0px)' : 'translateY(24px)',
            }}
          />
        </g>
        <path
          d='M12 21.35l-1.45-1.32C5.4 15.36 2 12.28 2 8.5 2 5.42 4.42 3 7.5 3c1.74 0 3.41.81 4.5 2.09C13.09 3.81 14.76 3 16.5 3 19.58 3 22 5.42 22 8.5c0 3.78-3.4 6.86-8.55 11.54L12 21.35z'
          fill='none'
          stroke='currentColor'
          strokeWidth='1.9'
        />
      </svg>
    </button>
  )
}
