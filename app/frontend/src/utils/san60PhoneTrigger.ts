export type SpectrumFrame = {
  frequencies: number[]
  powers: number[]
}

export function spectrumBandPeak(frame: SpectrumFrame | null | undefined, lowMhz: number, highMhz: number) {
  if (!frame || !Number.isFinite(lowMhz) || !Number.isFinite(highMhz) || lowMhz >= highMhz) return null
  const size = Math.min(frame.frequencies.length, frame.powers.length)
  let frequencyMhz = 0
  let powerDbm = Number.NEGATIVE_INFINITY
  for (let index = 0; index < size; index += 1) {
    const frequency = frame.frequencies[index]
    const power = frame.powers[index]
    if (frequency === undefined || power === undefined) continue
    if (!Number.isFinite(frequency) || !Number.isFinite(power) || frequency < lowMhz || frequency > highMhz) continue
    if (power > powerDbm) {
      frequencyMhz = frequency
      powerDbm = power
    }
  }
  return Number.isFinite(powerDbm) ? { frequencyMhz, powerDbm } : null
}

export function percentile(values: number[], ratio: number) {
  const sorted = values.filter(Number.isFinite).sort((left, right) => left - right)
  if (!sorted.length) return null
  const position = Math.min(sorted.length - 1, Math.max(0, (sorted.length - 1) * ratio))
  const low = Math.floor(position), high = Math.ceil(position)
  const lowValue = sorted[low]
  const highValue = sorted[high]
  if (lowValue === undefined || highValue === undefined) return null
  if (low === high) return lowValue
  return lowValue + (highValue - lowValue) * (position - low)
}

export function phoneSignalExceeded(
  currentDbm: number,
  baselineDbm: number,
  minimumDeltaDb: number,
  absoluteThresholdDbm: number,
) {
  return Number.isFinite(currentDbm)
    && Number.isFinite(baselineDbm)
    && currentDbm - baselineDbm >= minimumDeltaDb
    && currentDbm >= absoluteThresholdDbm
}
