import { describe, expect, it } from 'vitest'
import {
  createGroundPlan, parseGroundPlan, parseGroundPlanImport, PLAN_LIMITS,
  serializeGroundPlan, serializeQgcGroundPlan, summarizeGroundPlan, type GroundPlan,
} from '../groundStationPlan'
import { prepareFcuMission } from '../groundStationMission'
import { prepareWaypointRehearsal } from '../waypointRehearsal'

function draft(): GroundPlan {
  return { ...createGroundPlan(), speedMps: 5.25, items: [
    { id: 'a', kind: 'takeoff', lat: 32, lon: 118, altitudeM: 15 },
    { id: 'b', kind: 'waypoint', lat: 32.0005001, lon: 118.0002345, altitudeM: 25.25 },
  ] }
}

describe('ground station files and units', () => {
  it('preserves native points and settings without coordinate conversion', () => {
    const plan = { ...draft(), returnToLaunch: true }
    expect(parseGroundPlanImport(serializeGroundPlan(plan))).toEqual(plan)
    expect(summarizeGroundPlan(plan).waypointCount).toBe(1)
    expect(prepareWaypointRehearsal(plan).legs).toHaveLength(2)
  })

  it('validates only the incoming file against editor limits, preserving legacy snapshots', () => {
    const plan = draft()
    for (const speedMps of [0.001, 151]) {
      const file = serializeGroundPlan({ ...plan, speedMps })
      expect(parseGroundPlan(file).speedMps).toBe(speedMps)
      expect(() => parseGroundPlanImport(file)).toThrow(/速度/)
    }
    const item = plan.items[1]!
    item.lat = PLAN_LIMITS.maxLatitude
    expect(parseGroundPlanImport(serializeGroundPlan(plan))).toEqual(plan)
    item.lat = 89
    expect(() => parseGroundPlanImport(serializeGroundPlan(plan))).toThrow(/纬度/)
    item.lat = 32.1
    item.altitudeM = 30001
    expect(() => parseGroundPlanImport(serializeGroundPlan(plan))).toThrow(/高度/)
  })

  it('rejects multiple or misplaced launches on import and permits drafts without a takeoff', () => {
    const plan = draft()
    const takeoff = plan.items[0]!
    const point = plan.items[1]!
    for (const items of [[takeoff, { ...takeoff, id: 'second' }, point], [point, takeoff]]) {
      const source = serializeGroundPlan({ ...plan, items })
      expect(parseGroundPlan(source).items).toEqual(items)
      expect(() => parseGroundPlanImport(source)).toThrow(/起飞点/)
    }
    expect(parseGroundPlanImport(serializeGroundPlan({ ...plan, items: [point] })).items).toEqual([point])
  })

  it('round-trips QGC home altitude, vehicle settings and custom parameters without silently dispatching them', () => {
    const plan = draft()
    plan.items[1]!.qgcParameters = [3, 4, 0, null]
    const original = serializeQgcGroundPlan(plan, {
      vehicleType: 2, firmwareType: 3, plannedHomePosition: [32, 118, -27.8],
    })
    const imported = parseGroundPlanImport(original)
    expect(JSON.parse(serializeQgcGroundPlan(parseGroundPlanImport(serializeGroundPlan(imported))))).toEqual(JSON.parse(original))
    expect(prepareWaypointRehearsal(imported).legs).toHaveLength(1)
    expect(() => prepareFcuMission(imported)).toThrow(/自定义 QGC/)
  })
})

describe('real upload validation', () => {
  it('keeps default 0/null parameters compatible and compiles E7 coordinates, m/s and metres as before', () => {
    const plan = draft()
    plan.items[0]!.qgcParameters = [null, 0, null, 0]
    plan.returnToLaunch = true
    const rows = prepareFcuMission(plan)
    expect(rows.map(row => [row.seq, row.command])).toEqual([[0, 22], [1, 178], [2, 16], [3, 20]])
    expect(rows[1]).toMatchObject({ param1: 1, param2: 5.25 })
    expect(rows[2]).toMatchObject({ x: 320005001, y: 1180002345, z: 25.25, frame: 3 })
  })

  it('checks actual command order and coordinate collisions after E7 rounding', () => {
    const plan = draft()
    plan.items.unshift({ ...plan.items[0]!, id: 'roi', kind: 'roi' })
    expect(() => prepareFcuMission(plan)).toThrow(/起飞/)
    plan.items.shift()
    Object.assign(plan.items[1]!, { lat: 32.00000004, lon: 118 })
    expect(() => prepareFcuMission(plan)).toThrow(/航点 1.*重合/)
  })

  it('keeps simulator and real upload limits separate', () => {
    const plan = draft()
    plan.speedMps = 21
    expect(prepareWaypointRehearsal(plan).legs).toHaveLength(1)
    expect(() => prepareFcuMission(plan)).toThrow(/20 m/)
    plan.speedMps = 20
    plan.items[1]!.altitudeM = 121
    expect(() => prepareFcuMission(plan)).toThrow(/120 m/)
    plan.items[1]!.altitudeM = 120
    expect(prepareFcuMission(plan)).toHaveLength(3)
    plan.rally.push({ id: 'r', lat: 32, lon: 118, altitudeM: 15 })
    expect(() => prepareFcuMission(plan)).toThrow(/集结点/)
  })

  it('counts speed and optional return, but not HOME, against the upload limit', () => {
    const plan = draft()
    for (let n = 2; n <= 252; n++) {
      plan.items.push({ ...plan.items[1]!, id: 'wp' + n, lat: 32 + n / 1000 })
    }
    expect(prepareFcuMission(plan)).toHaveLength(254)
    plan.returnToLaunch = true
    expect(() => prepareFcuMission(plan)).toThrow(/254/)
    plan.items.pop()
    expect(prepareFcuMission(plan)).toHaveLength(254)
  })
})
