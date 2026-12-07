// onsolved_fix.h - astar_solved_uaf_fix (GitHub issue 8, docs\issue8_building_crash.md): a base-game use-after-free in
// AStarPathFinder::OnSolved (0xB4D7E0) that crashed a player's game (0xC0000005 at stonehearthd.dll+0xB8F090).
//
// What the engine does: OnSolved(this, path, &closest) reads the solved destination's id at entry (0xB4D81C: call
// get_q8 0xB8F090 = return [dst+8]; 0xB4D821: mov [rbp-60h], rax) and then calls the Lua solved callback. In the base
// game's stonehearth\components\pathfinder\astar_search.lua, AStarSearch:_on_solved runs the action's callback and then
// self:remove_destination(id, cb) -> self._pathfinder:remove_destination(...) for the solved destination: the
// destination is removed and freed INSIDE the callback. When the callback accepts the solution, OnSolved reads the id a
// second time through the now dangling pointer (0xB4E771-0xB4E77F below) and stores it in this+0x168
// (solution_dst_id). Every other path of OnSolved uses the copy saved at entry ([rbp-60h]: 0xB4E061, 0xB4ED6A).
//
// With the Windows NT heap the freed block stays mapped, so the stale read returns the old id and nothing happens. With
// the segment heap (the lower-memory copy Stonehearth_Expanded.exe, launcher segment_heap=auto) a freed page can be
// decommitted at once, and the read faults: issue 8's dump, after 98 minutes of building.
//
// The patch: the 15 bytes of that second read become `mov rax, [rbp-60h]` + two NOPs, i.e. the id saved at entry. Same
// value whenever the destination is still alive (a destination's id never changes: remove_destination looks it up by it),
// and no read of freed memory when it is not. rcx (the old call's argument) is not live after the call (the code stores
// rax and jumps to the common exit), so leaving it unchanged is fine.
#pragma once
#include <cstdint>
#include <cstring>

namespace osfix {
static const uint32_t kRvaOnSolved = 0xB4D7E0, kRvaEntrySave = 0xB4D81C, kRvaSite = 0xB4E771, kRvaAfter = 0xB4E780;
static const size_t kLen = 15;
// 0xB4E771  48 8B 85 40 03 00 00   mov rax, [rbp+340h]     (&closest, OnSolved's 3rd argument spilled)
// 0xB4E778  48 8B 08               mov rcx, [rax]          (closest: freed by the Lua callback)
// 0xB4E77B  E8 70 EC 4B FF         call 0x18000D3F0         (thunk -> get_q8 0xB8F090: mov rax, [rcx+8]; ret)
static const uint8_t kStock[kLen] = { 0x48, 0x8B, 0x85, 0x40, 0x03, 0x00, 0x00, 0x48, 0x8B, 0x08, 0xE8, 0x70, 0xEC, 0x4B, 0xFF };
// 48 8B 45 A0   mov rax, [rbp-60h]   (the id read at entry)
// 0F 1F 84 00 00 00 00 00   nop dword [rax+rax+0]  (8-byte NOP)
// 0F 1F 00      nop dword [rax]        (3-byte NOP)
static const uint8_t kPatched[kLen] = { 0x48, 0x8B, 0x45, 0xA0, 0x0F, 0x1F, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0F, 0x1F, 0x00 };
// 0xB4D81C  E8 CF FB 4B FF   call 0x18000D3F0 (get_q8 of *param_3 at entry);  0xB4D821  48 89 45 A0   mov [rbp-60h], rax
static const uint8_t kEntrySave[9] = { 0xE8, 0xCF, 0xFB, 0x4B, 0xFF, 0x48, 0x89, 0x45, 0xA0 };
// 0xB4E780  49 89 85 68 01 00 00   mov [r13+168h], rax  (this->solution_dst_id)
static const uint8_t kAfter[7] = { 0x49, 0x89, 0x85, 0x68, 0x01, 0x00, 0x00 };
// OnSolved's prologue sets rbp = rsp - 0x2E8 and keeps it (lea rbp, [rsp-2E8h]); the frame is the one both reads use
static const uint8_t kPrologueRbp[8] = { 0x48, 0x8D, 0xAC, 0x24, 0x18, 0xFD, 0xFF, 0xFF };
static const uint32_t kRvaPrologueRbp = 0xB4D7F6;

enum State { kStockCode = 0, kAlreadyPatched = 1, kDiffers = -1 };
// eng(rva) -> pointer to the engine image's bytes at that RVA (the loaded module, or a file mapping in the tests)
template <class At> int state(At eng) {
    if (memcmp(eng(kRvaEntrySave), kEntrySave, sizeof(kEntrySave)) != 0) return kDiffers;
    if (memcmp(eng(kRvaAfter), kAfter, sizeof(kAfter)) != 0) return kDiffers;
    if (memcmp(eng(kRvaPrologueRbp), kPrologueRbp, sizeof(kPrologueRbp)) != 0) return kDiffers;
    const uint8_t* site = eng(kRvaSite);
    if (memcmp(site, kStock, kLen) == 0) return kStockCode;
    if (memcmp(site, kPatched, kLen) == 0) return kAlreadyPatched;
    return kDiffers;
}
}  // namespace osfix
