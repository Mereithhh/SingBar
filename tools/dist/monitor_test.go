package clashapi

import (
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"

	"github.com/sagernet/sing-box/common/trafficcontrol"
	C "github.com/sagernet/sing-box/constant"

	"github.com/gofrs/uuid/v5"
)

func TestSingBarSamples(t *testing.T) {
	var m monitor
	row := func() trafficcontrol.SingBarRow {
		return trafficcontrol.SingBarRow{TrackerMetadata: &trafficcontrol.TrackerMetadata{ID: uuid.Must(uuid.NewV4()), Upload: new(atomic.Int64), Download: new(atomic.Int64)}}
	}
	a, b, c, dns := row(), row(), row(), row()
	dns.OutboundType = C.TypeDNS
	rows := []trafficcontrol.SingBarRow{a, b, dns}
	full, delta := m.sample(rows, "", "a")
	if delta || len(full["connections"].([]connectionObject)) != 2 {
		t.Fatal("full")
	}
	idle, delta := m.sample(rows, "a", "b")
	if !delta || len(idle["changes"].(map[string][2]int64)) != 0 || len(idle["connections"].([]connectionObject)) != 0 {
		t.Fatal("idle")
	}
	b.Down = b.Download.Add(1234)
	b.Up = b.Upload.Add(56)
	if full["connections"].([]connectionObject)[1].Download.Load() != 0 {
		t.Fatal("prior frame mutated")
	}
	frame, delta := m.sample([]trafficcontrol.SingBarRow{b, c}, "b", "c")
	if !delta || frame["count"] != 2 || frame["changes"].(map[string][2]int64)[b.ID.String()] != [2]int64{1234, 56} ||
		frame["removed"].([]string)[0] != a.ID.String() || frame["connections"].([]connectionObject)[0].ID != c.ID {
		t.Fatal("same-size replacement with counters")
	}
	lost, delta := m.sample(rows, "b", "d")
	if delta || len(lost["connections"].([]connectionObject)) != 2 {
		t.Fatal("stale cursor")
	}
	large, _ := m.sample(make([]trafficcontrol.SingBarRow, sampleLimit+1), "d", "e")
	if large != nil || m.last != nil || m.cursor != "" {
		t.Fatal("bounded memory")
	}
}

func TestSingBarOptIn(t *testing.T) {
	handler := singBarMonitor(trafficcontrol.NewManager(), func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(202) })
	for _, query := range []string{"", "?interval=100", "?singbar=2", "?singbar=1"} {
		req := httptest.NewRequest(http.MethodGet, "/connections"+query, nil)
		if query == "?singbar=1" {
			req.Header.Set("Upgrade", "websocket")
		}
		w := httptest.NewRecorder()
		handler(w, req)
		if w.Code != 202 {
			t.Fatal("altered existing API")
		}
	}
}
