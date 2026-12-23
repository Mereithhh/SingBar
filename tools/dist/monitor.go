// SPDX-License-Identifier: GPL-3.0-or-later
// SingBarCore changes, 2026-12-23. Built into the pinned clashapi package.
// Only the authenticated local dashboard opts in. No work on packet paths.
package clashapi

import (
	"net/http"
	"sync"
	"sync/atomic"

	"github.com/sagernet/sing-box/common/trafficcontrol"
	C "github.com/sagernet/sing-box/constant"

	"github.com/go-chi/render"
	"github.com/gofrs/uuid/v5"
)

const sampleLimit = 8192

type sampleCounters struct {
	down, up int64
	seen     bool
}

// One cursor for the whole controller, never a cache per request or token.
// Only IDs and byte counters survive a poll. A stale cursor, second reader,
// lost response or new process always resynchronizes with a full sample.
type monitor struct {
	mu     sync.Mutex
	cursor string
	last   map[uuid.UUID]sampleCounters
	round  bool
}

func singBarMonitor(manager *trafficcontrol.Manager, standard http.HandlerFunc) http.HandlerFunc {
	var m monitor
	return func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("singbar") != "1" || r.Header.Get("Upgrade") != "" {
			standard(w, r)
			return
		}
		next, err := uuid.NewV4()
		if err != nil {
			standard(w, r)
			return
		}
		base := r.URL.Query().Get("since")
		// The lock protects a small private index only. Never hold it during
		// a socket write or when serializing connection metadata.
		m.mu.Lock()
		live, down, up := manager.SingBarSnapshot(len(m.last), sampleLimit)
		body, incremental := m.sample(live, base, next.String())
		m.mu.Unlock()
		if body == nil {
			standard(w, r)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-SingBar-Next", next.String())
		if incremental {
			w.Header().Set("X-SingBar-Base", base)
		} else {
			// A reset is an ordinary complete snapshot. Avoid the runtime
			// memory walk only on updates that do not return this field.
			body["memory"] = inuseMemory()
		}
		body["downloadTotal"], body["uploadTotal"] = down, up
		render.JSON(w, r, body)
	}
}

func (m *monitor) sample(live []trafficcontrol.SingBarRow, base, next string) (render.M, bool) {
	if len(live) > sampleLimit {
		m.last, m.cursor = nil, ""
		return nil, false
	}
	delta := base != "" && base == m.cursor
	if !delta {
		m.last = make(map[uuid.UUID]sampleCounters, len(live))
	}
	// Each unique tracker occurs once per snapshot. Toggle the mark to
	// avoid resetting every retained entry with a second map write.
	m.round = !m.round
	added := make([]connectionObject, 0)
	removed := make([]string, 0)
	changes := make(map[string][2]int64)
	for _, conn := range live {
		if conn.OutboundType == C.TypeDNS {
			continue
		}
		down, up := conn.Down, conn.Up
		if old, ok := m.last[conn.ID]; !ok {
			// ID, start time, chosen chain, rule and inbound metadata are
			// fixed at join. Avoid reading ClosedAt, written concurrently.
			var frozenDown, frozenUp atomic.Int64
			frozenDown.Store(down)
			frozenUp.Store(up)
			added = append(added, connectionObject{
				ID: conn.ID, CreatedAt: conn.CreatedAt, Metadata: conn.Metadata,
				Rule: conn.Rule, Chain: conn.Chain, Upload: &frozenUp, Download: &frozenDown,
			})
		} else if down != old.down || up != old.up {
			changes[conn.ID.String()] = [2]int64{down, up}
		}
		m.last[conn.ID] = sampleCounters{down, up, m.round}
	}
	for id, counter := range m.last {
		if counter.seen != m.round {
			removed = append(removed, id.String())
			delete(m.last, id)
		}
	}
	if len(removed) > 0 && len(m.last) == 0 {
		m.last = make(map[uuid.UUID]sampleCounters)
	}
	m.cursor = next
	if !delta {
		return render.M{"connections": added}, false
	}
	return render.M{"connections": added, "removed": removed, "changes": changes, "count": len(m.last)}, true
}
