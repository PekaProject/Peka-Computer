# M1 devices

English · [Русский](ru/DEVICES.md)

A guest issues `sys` with a port number and one i32 argument. For larger transfers the argument points to a buffer in guest RAM. The [ABI reference](ABI.md#devices) lists each port.

While the VM waits, the [computer](../computer/machine/computer.lua) validates the request and runs the device handler. Results fit in one i32. Unknown or unavailable ports return -1. Invalid arguments usually return -2.

Only the host opens files and audio sources. A guest requests a resource by its number in the host table.

| Device | Per-machine state | Host responsibility |
| --- | --- | --- |
| Serial | Last 1024 bytes | Consume text |
| Clocks and sleep | Active time and wake deadline | Supply monotonic time and UTC separately. Yield until the deadline |
| Keyboard | Current mask, changes and [text input](../computer/machine/text.lua) | Map keys and deliver UTF-8 and control characters |
| [Mouse](../computer/machine/pointer.lua) | Mode and up to 32 events | Report clicks or relative motion |
| [Network adapter](ABI.md#network-adapter) | Address, link and queues up to 64 KiB per local socket | Handle streams, datagrams, waits and access requests on port 37 |
| [Font ROM](GRAPHICS.md#text-and-font-rom) | Available to both graphics devices with a shared host Unicode table | Return a glyph mask on port 38 |
| [Power](KERNEL.md#kernel-ports) | Pending press, shutdown or restart | Handle port 39 and stop or restart after the kernel saves its data |
| [Resources](../computer/machine/resources.lua) | ID table and pending read | Attach immutable data |
| [Bus](../computer/machine/bus.lua) and [storage](../computer/machine/sectors.lua) | Handles, media generations and page index | Persist pages and enforce write access |
| [USB](../computer/README.md#usb) | Two ports, events and device messages | Attach handlers or open a Shared USB folder |
| [D2 Graphics](GRAPHICS.md) | Outputs, dimensions, palette, video RAM, sprites, pointer and last RGBA frame | Map displays to outputs and present changed frames |
| [3D accelerator](RASTER.md) | Scratch buffers, current command and remaining cost | Allocate time. The normal video path presents frames |
| [Sound card](../computer/machine/sound.lua) | Samples, voices and one music channel | Start, adjust or stop playback |

The [pool](../computer/machine/pool.lua) shares verified code. Devices, memory, execution state and resource permissions belong to each machine. A voice ID from one computer cannot control another. Hosts may share read-only resources.

## Limits and background work

RAM is zero-based and little-endian. Check the entire range before copying. Devices that need data after the guest resumes must keep their own copy.

One `computer:run` accepts up to 64 device calls. A resource read can span slices at 64 bytes per unit. A frame transfer or a single sample upload is indivisible. Account for presentation and audio time separately from instructions.

Release keys and mouse buttons on focus loss. The host chooses how to schedule background work.

## Indexed video

Port 8 copies 256 RGB entries. Port 9 checks all 64,000 indices. The [converter](../computer/machine/indexed.lua) reuses one RGBA buffer but publishes an independent snapshot. Once the call returns, the guest can edit the frame and palette.

Port 26 accepts all [video modes](GRAPHICS.md). An INDEX8 request includes its own palette, independent of port 8. See [frame formats](ABI.md#video-and-input).

## Sound card

D2 PCM supports effects and a stereo stream. D2 Sound FM adds synthesis and is part of the factory configuration. A host profile can disable sound with `sound=false` or map track numbers to approved resources with `tracks`. Query `D2_AUDIO_CAPS` before playback.

A card holds up to 256 mono PCM8 samples, 64 KiB each and 2 MiB in total. The host loads a sample once and reuses it. Each of the 32 voices has its own ID, volume, pitch and pan. The guest can query a voice's status by its opaque ID. Setting the same value again leaves the mixer alone.

The independent music channel plays either an FM score from guest memory or a host-approved stream. Both use the same volume, pause and loop controls. Removing the machine stops all sources.

## PCM input

D2 PCM and D2 Sound FM report `D2_AUDIO_INPUT` when the host supplies input. Request access each time you open it.

1. Call `d2_capture_open()` on user action. While `d2_capture_rate()` returns zero, yield between polls.
2. Read `d2_capture_channels()`. Each frame has one or two signed little-endian 16-bit samples. Stereo is interleaved.
3. Pass the buffer and its capacity in frames to `d2_capture_read(samples, frames)`. Zero means no new data yet. A request and the queue each hold at most 32 KiB. Overflow drops the oldest frames. `d2_capture_lost()` counts losses since opening.
4. Call `d2_capture_close()` even on failure.

Port 40 reports missing input or card access (-1), invalid buffer (-2), device failure (-5), denial or timeout (-13) and an existing owner (-16).

## Stereo stream

Programs with their own mixer can send pairs of S16LE samples through [port 35](ABI.md). Each card has one quarter-second queue independent of FM and effects. Reset, stop and inaudible mode release the output. After restore the guest continues with its next block.

## Real-time synthesis

[Port 21](ABI.md) validates and copies a bank and events. The guest may free the source memory immediately. The card works entirely with guest data. A host can disable this feature with `fm=false`.

The [synthesizer](../computer/machine/fm.lua) has 32 two-operator voices. A layered instrument takes two. A new voice replaces a released voice first, then the oldest. The card supports serial and additive connections, feedback, four waveforms, envelopes, vibrato, tremolo, sustain, pitch bend and panning. It approximates OPL levels and envelopes.

Call `card:update()` regularly, even while the guest sleeps. The synthesizer targets about 200 ms of stereo PCM16 at 22,400 Hz, or 17,920 bytes plus mixer tables and buffers. It refills after 40 ms of playback. A long pause on the host thread can cause gaps. Pause and volume act on the source. Looping rereads the events from memory. The PCM buffer size stays constant for longer tracks.

## Connecting an audio backend

This d2cc example plays A4 for 0.75 seconds. The card copies the data on the call. Keep the guest running long enough for playback.

```c
#include "d2.h"

int play_note(void) {
    static const d2_u8 patch[36] = {[11]=32, [12]=240, [13]=15};
    static const d2_u32 notes[] = {0, 0x007f4590, 105, 0x00004580};
    int caps = d2_sys(D2_AUDIO_CAPS, 0);
    if (caps < 0 || !(caps & D2_AUDIO_FM)) return -1;
    d2_fm_score score = {7, 140, 140, (d2_u32)patch, 1, (d2_u32)notes, 2};
    return d2_sys(D2_FM_PLAY, (int)&score);
}
```

Create a card with `machine.sound.new(output)` and pass it to `machine.computer.new(image, {sound=card})`. Functions in `output` receive no implicit first argument. Sample references and source IDs stay on the host.

| Output functions | Contract |
| --- | --- |
| `load(slot, rate, pcm)` and `play(sample, volume, pitch)` | Load a mono PCM8 sample and return a reference. Playback returns a positive source ID |
| `update(id, volume, pitch)` and optional `pan(id, value)` | Volume 0-1, pitch as a speed multiplier and pan 0-255 |
| `stream(rate, initial, volume)` and `time(id)` | Start stereo PCM16, returning an ID and refill function. Report elapsed playback in seconds |
| `track(slot, volume, loop)` | Open an approved stream. Return a positive ID or `nil` or 0 on failure |
| `pause(id)`, `resume(id)` and `volume(id, value)` | Control music playback |
| `active(id)` and `stop(id)` | Query or stop any source |
| Optional `release()` | Free adapter resources when the card closes |

PCM and music backends can be installed independently. The pool closes the card on removal. Otherwise call `card:close()` yourself.

## Signature verification

Port 43 reports the computer version. A host can supply `machine.platform` with a `crypto` adapter. `sha256(data)` returns 32 bytes and `ed25519_verify(key, message, signature)` returns `true` for a valid signature. Both take binary strings.

The [C header](../computer/sdk/include/d2_crypto.h) defines five 32-bit words. Both operations start with opcode, data address and length. For operation 1, word four points to the SHA-256 output and word five is zero. Input is limited to 512 KiB. For operation 2 the last two words point to the 32-byte public key and 64-byte signature. Messages are limited to 16 KiB. Only a return value of 1 indicates a valid signature.

## Adding a device

Document the port arguments, limits, cost and errors in the [ABI](ABI.md). Add an SDK wrapper and a machine handler. Let the host handle external I/O and cleanup. The [peripheral tests](../computer/tests/peripherals.lua) show how to check invalid requests and isolation between machines.
