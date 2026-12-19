import type {LiveAudio,LiveCheckpoint} from "./StudyPlayback.ts"

// Keep one extra frame beyond the viewer window for a tick already in flight.
const MAX_FRAMES=601, MAX_BYTES=96*1024*1024
const MONITOR_OVERHEAD=1024
const INVALID="Invalid live solver checkpoint size"
const EXPIRED="This solver checkpoint is no longer available. Select a more recent frame."

type Inputs=Readonly<Record<string,number>>
export interface PhysicalAudio {
  readonly monitor:LiveAudio
  readonly originMs:number
  readonly frames:number
}
interface SavedFrame {
  readonly ms:number
  readonly targetMs:number
  readonly state:LiveCheckpoint
  readonly physical?:PhysicalAudio
  readonly inputs:Inputs
}

function size(frame:SavedFrame) {
  return frame.state.bytes+(frame.physical ? frame.physical.monitor.bytes ?? MONITOR_OVERHEAD : 0)
}

/** Private to one worker session. IDs never repeat across branches or resets.
 * The viewer gets only a ticket and the control values at the solved frame. */
export class LiveHistory {
  private readonly frames=new Map<number,SavedFrame>()
  private sequence=0
  private bytes=0

  clear() {
    this.frames.clear()
    this.bytes=0
  }

  save(frame:SavedFrame) {
    const physicalBytes=frame.physical?.monitor.bytes ?? MONITOR_OVERHEAD
    if (!Number.isSafeInteger(frame.state.bytes) || frame.state.bytes<0 ||
        !Number.isSafeInteger(physicalBytes) || physicalBytes<0) throw new RangeError(INVALID)
    const id=++this.sequence
    this.frames.set(id,frame)
    this.bytes+=size(frame)
    let oldest=this.frames.keys().next().value!
    while (oldest!==id && (this.frames.size>MAX_FRAMES || this.bytes>MAX_BYTES)) {
      this.remove(oldest)
      oldest=this.frames.keys().next().value!
    }
    return {id,oldest,inputs:frame.inputs}
  }

  get(id:number) {
    const frame=this.frames.get(id)
    if (!frame) throw new RangeError(EXPIRED)
    return frame
  }

  truncate(id:number) {
    this.get(id)
    for (const key of this.frames.keys()) if (key>id) this.remove(key)
  }

  private remove(id:number) {
    this.bytes-=size(this.get(id))
    this.frames.delete(id)
  }
}
