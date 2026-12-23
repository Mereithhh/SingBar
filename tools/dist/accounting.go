// SPDX-License-Identifier: GPL-3.0-or-later
// SingBarCore changes, 2026-12-23. Read-only extension of trafficcontrol.
package trafficcontrol

import "github.com/gofrs/uuid/v5"

type SingBarRow struct {
	*TrackerMetadata
	Down, Up int64
}

// Use the same lock and accounting as Manager.Total, but take only one
// reading of each counter for both the connection table and the totals.
// No encoding, allocation of connection objects or network I/O under lock.
func (m *Manager) SingBarSnapshot(hint, limit int) (rows []SingBarRow, down, up int64) {
	rows = make([]SingBarRow, 0, hint)
	m.closedConnectionsAccess.Lock()
	defer m.closedConnectionsAccess.Unlock()
	down, up = m.closedDownloadTotal, m.closedUploadTotal
	for e := m.closedConnections.Front(); e != nil; e = e.Next() {
		down += e.Value.Download.Load()
		up += e.Value.Upload.Load()
	}
	m.connections.Range(func(_ uuid.UUID, tracker Tracker) bool {
		meta := tracker.Metadata()
		d, u := meta.Download.Load(), meta.Upload.Load()
		rows = append(rows, SingBarRow{meta, d, u})
		down += d
		up += u
		// One extra row tells the caller to discard these partial totals
		// and use the standard handler instead.
		return len(rows) <= limit
	})
	return
}
