// No layout or scene assumptions. Draw each frame from absolute time in seconds.
function createStoryClock({ audio = null, duration, render, onState = () => {} }) {
  if (!Number.isFinite(duration) || duration <= 0) throw new RangeError('Invalid duration')
  let time = 0, frame = 0, base = 0, generation = 0, state = 'paused'
  const clamp = t => Math.max(0, Math.min(duration, t))
  function report(next) {
    if (state !== next) {
      state = next
      onState(next)
    }
  }
  function paint(t) {
    time = clamp(t)
    render(time, duration)
  }
  function now() {
    return audio ? audio.currentTime : (performance.now() - base) / 1000
  }
  function stop(next) {
    generation++
    cancelAnimationFrame(frame)
    audio?.pause()
    report(next)
  }
  function finish() {
    if (state === 'destroyed') return
    paint(duration)
    stop('ended')
  }
  function tick() {
    if (state !== 'playing') return
    const t = now()
    if (t >= duration || audio?.ended) return finish()
    paint(t)
    if (state === 'playing') frame = requestAnimationFrame(tick)
  }
  function seek(t) {
    if (state === 'destroyed') return
    if (!Number.isFinite(t)) throw new RangeError('Invalid seek time')
    const target = clamp(t)
    if (audio) audio.currentTime = target
    base = performance.now() - target * 1000
    if (target === duration) return finish()
    if (state === 'ended') report('paused')
    paint(target)
  }
  function pause() {
    if (state !== 'playing' && state !== 'starting') return
    if (state === 'playing') paint(now())
    stop('paused')
  }
  async function play() {
    if (state === 'destroyed' || state === 'playing' || state === 'starting') return
    if (time >= duration) seek(0)
    const token = ++generation
    report('starting')
    try {
      if (audio) await audio.play()
    } catch (error) {
      if (token !== generation) return
      stop('paused')
      throw error
    }
    if (token !== generation) return
    base = performance.now() - time * 1000
    report('playing')
    tick()
  }
  function interrupted() {
    if (audio.paused && !audio.ended && state === 'playing') pause()
  }
  function failed() {
    if (state !== 'destroyed' && state !== 'starting') stop('error')
  }
  audio?.addEventListener('ended', finish)
  audio?.addEventListener('pause', interrupted)
  audio?.addEventListener('error', failed)
  paint(0)
  return {
    play, pause, seek,
    get currentTime() { return time },
    get state() { return state },
    destroy() {
      audio?.removeEventListener('ended', finish)
      audio?.removeEventListener('pause', interrupted)
      audio?.removeEventListener('error', failed)
      stop('destroyed')
    }
  }
}
