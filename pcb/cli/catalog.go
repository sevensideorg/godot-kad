package main

import (
	"context"
	"database/sql"
	"encoding/csv"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

type permission struct {
	CommercialUse string `json:"commercialUse"`
	Cache         string `json:"cache"`
	ProjectShare  string `json:"projectShare"`
	Redistribute  string `json:"redistribute"`
	Evidence      string `json:"evidence"`
}
type priceBreak struct {
	Quantity  int    `json:"quantity"`
	UnitPrice string `json:"unitPrice"`
}
type partValue struct {
	Value float64 `json:"value"`
	Unit  string  `json:"unit"`
}
type catalogPart struct {
	Provider      string               `json:"provider"`
	SKU           string               `json:"sku"`
	Manufacturer  string               `json:"manufacturer"`
	MPN           string               `json:"mpn"`
	Package       string               `json:"package"`
	Source        string               `json:"source"`
	Rights        permission           `json:"rights"`
	FetchedAt     string               `json:"fetchedAt"`
	ValidUntil    string               `json:"validUntil"`
	Stock         *int                 `json:"stock,omitempty"`
	MOQ           int                  `json:"moq"`
	OrderMultiple int                  `json:"orderMultiple"`
	Currency      string               `json:"currency"`
	Prices        []priceBreak         `json:"prices"`
	Assembly      *bool                `json:"assembly,omitempty"`
	Service       string               `json:"service"`
	Class         string               `json:"class"`
	SetupFee      *string              `json:"setupFee,omitempty"`
	Parameters    map[string]partValue `json:"parameters"`
	Asset         string               `json:"asset,omitempty"`
}

func success(data any) obj {
	return obj{"apiVersion": "1", "ok": true, "revision": nil, "data": data, "errors": []obj{}}
}
func catalogPath() string {
	root, _ := os.UserCacheDir()
	return filepath.Join(root, "pcb-studio", "catalog.db")
}
func openCatalog(ctx context.Context, path string) (*sql.DB, error) {
	if path == "" {
		return nil, errors.New("choose a catalog database")
	}
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	fail := func(e error) (*sql.DB, error) { db.Close(); return nil, e }
	if _, err = db.ExecContext(ctx, "PRAGMA busy_timeout=5000"); err != nil {
		return fail(err)
	}
	var version int
	if err = db.QueryRowContext(ctx, "PRAGMA user_version").Scan(&version); err != nil {
		return fail(err)
	}
	if version > 1 {
		return fail(errors.New("catalog version is newer than this CLI"))
	}
	if version == 0 {
		_, err = db.ExecContext(ctx, `BEGIN;
CREATE TABLE IF NOT EXISTS parts(provider TEXT NOT NULL,sku TEXT NOT NULL,manufacturer TEXT NOT NULL,mpn TEXT NOT NULL,package TEXT NOT NULL,fetched TEXT NOT NULL,payload TEXT NOT NULL,PRIMARY KEY(provider,sku));
CREATE INDEX IF NOT EXISTS part_identity ON parts(manufacturer,mpn);
PRAGMA user_version=1;
COMMIT;`)
		if err != nil {
			return fail(err)
		}
	}
	return db, nil
}
func unitValue(p partValue) (float64, string, error) {
	scale := map[string]float64{"V": 1, "mV": .001, "A": 1, "mA": .001, "uA": 1e-6, "ohm": 1, "kohm": 1e3, "Mohm": 1e6, "F": 1, "uF": 1e-6, "nF": 1e-9, "pF": 1e-12, "W": 1, "mW": .001, "Hz": 1, "kHz": 1e3, "MHz": 1e6, "mm": 1, "%": 1, "C": 1}
	base := map[string]string{"mV": "V", "mA": "A", "uA": "A", "kohm": "ohm", "Mohm": "ohm", "uF": "F", "nF": "F", "pF": "F", "mW": "W", "kHz": "Hz", "MHz": "Hz"}
	s, ok := scale[p.Unit]
	if !ok || math.IsInf(p.Value, 0) || math.IsNaN(p.Value) {
		return 0, "", errors.New("unsupported unit or nonfinite specification")
	}
	u := p.Unit
	if b := base[u]; b != "" {
		u = b
	}
	return p.Value * s, u, nil
}
func money(s string) (int64, error) {
	if s == "" || strings.ContainsAny(s, "eE+-") {
		return 0, errors.New("expected nonnegative decimal price")
	}
	split := strings.Split(s, ".")
	if len(split) > 2 || len(split) == 2 && len(split[1]) > 6 {
		return 0, errors.New("price supports six decimals")
	}
	n, err := strconv.ParseInt(split[0], 10, 64)
	if err != nil || n < 0 || n > 1e9 {
		return 0, errors.New("invalid price")
	}
	fraction := int64(0)
	if len(split) == 2 {
		if split[1] == "" {
			return 0, errors.New("invalid price")
		}
		fraction, err = strconv.ParseInt(split[1]+strings.Repeat("0", 6-len(split[1])), 10, 64)
	}
	if err != nil {
		return 0, err
	}
	return n*1e6 + fraction, nil
}
func validatePart(p catalogPart) error {
	if p.Provider != "lcsc" && p.Provider != "jlcpcb" && p.Provider != "file" {
		return errors.New("provider must be file, lcsc or jlcpcb")
	}
	for _, s := range []string{p.SKU, p.Manufacturer, p.MPN, p.Package, p.Source, p.Rights.Evidence} {
		if strings.TrimSpace(s) == "" || len(s) > 2048 || strings.ContainsAny(s, "\r\n\x00") {
			return errors.New("part identity, source and rights evidence are required")
		}
	}
	for _, v := range []string{p.Rights.CommercialUse, p.Rights.Cache, p.Rights.ProjectShare, p.Rights.Redistribute} {
		if v != "allowed" && v != "denied" && v != "unknown" {
			return errors.New("rights must be allowed, denied or unknown")
		}
	}
	if p.Rights.Cache != "allowed" {
		return errors.New("catalog storage requires cache permission")
	}
	t, err := time.Parse(time.RFC3339, p.FetchedAt)
	if err != nil || t.After(time.Now().Add(time.Minute)) {
		return errors.New("invalid fetchedAt")
	}
	expiry, err := time.Parse(time.RFC3339, p.ValidUntil)
	if err != nil || !expiry.After(t) {
		return errors.New("validUntil must follow fetchedAt")
	}
	if p.Stock != nil && (*p.Stock < 0 || *p.Stock > 1e9) || p.MOQ < 0 || p.MOQ > 1e9 || p.OrderMultiple < 0 || p.OrderMultiple > 1e9 {
		return errors.New("invalid quantity")
	}
	if len(p.Prices) > 0 && (len(p.Currency) != 3 || p.Currency != strings.ToUpper(p.Currency)) {
		return errors.New("prices require an uppercase currency code")
	}
	prev := 0
	for _, tier := range p.Prices {
		if tier.Quantity <= prev {
			return errors.New("price quantities must be positive and increasing")
		}
		if _, err = money(tier.UnitPrice); err != nil {
			return err
		}
		prev = tier.Quantity
	}
	if p.SetupFee != nil {
		if _, err = money(*p.SetupFee); err != nil {
			return err
		}
	}
	for _, v := range p.Parameters {
		if _, _, err = unitValue(v); err != nil {
			return err
		}
	}
	if p.Class != "" && p.Class != "basic" && p.Class != "extended" && p.Class != "promotional" && p.Class != "unknown" {
		return errors.New("invalid assembly class")
	}
	if p.Assembly != nil && (p.Provider != "jlcpcb" || p.Service == "") {
		return errors.New("assembly claims require a JLCPCB service")
	}
	return nil
}
func readCatalog(input string) ([]catalogPart, error) {
	if strings.EqualFold(filepath.Ext(input), ".csv") {
		f, err := os.Open(input)
		if err != nil {
			return nil, err
		}
		defer f.Close()
		reader := csv.NewReader(io.LimitReader(f, 16<<20))
		header, err := reader.Read()
		if err != nil {
			return nil, err
		}
		var parts []catalogPart
		for {
			row, e := reader.Read()
			if e == io.EOF {
				break
			}
			if e != nil {
				return nil, e
			}
			fields := map[string]string{}
			for i, k := range header {
				fields[k] = row[i]
			}
			p := catalogPart{Provider: fields["provider"], SKU: fields["sku"], Manufacturer: fields["manufacturer"], MPN: fields["mpn"], Package: fields["package"], Source: fields["source"], FetchedAt: fields["fetchedAt"], ValidUntil: fields["validUntil"], Currency: fields["currency"], Class: fields["class"], Service: fields["service"], Asset: fields["asset"]}
			for key, target := range map[string]any{"rights": &p.Rights, "stock": &p.Stock, "moq": &p.MOQ, "orderMultiple": &p.OrderMultiple, "prices": &p.Prices, "assembly": &p.Assembly, "setupFee": &p.SetupFee, "parameters": &p.Parameters} {
				if fields[key] != "" {
					if err = json.Unmarshal([]byte(fields[key]), target); err != nil {
						return nil, fmt.Errorf("%s: %w", key, err)
					}
				}
			}
			parts = append(parts, p)
			if len(parts) > 100000 {
				return nil, errors.New("too many parts")
			}
		}
		return parts, nil
	}
	file, err := inputFile(input)
	if err != nil {
		return nil, err
	}
	b, _ := json.Marshal(file["parts"])
	var parts []catalogPart
	err = json.Unmarshal(b, &parts)
	if err == nil && len(parts) == 0 {
		err = errors.New("expected nonempty parts array")
	}
	return parts, err
}
func importCatalog(ctx context.Context, path, input string) (obj, error) {
	parts, err := readCatalog(input)
	if err != nil {
		return failure(2, err.Error()), nil
	}
	for _, p := range parts {
		if err = validatePart(p); err != nil {
			return failure(2, p.SKU+": "+err.Error()), nil
		}
	}
	db, err := openCatalog(ctx, path)
	if err != nil {
		return nil, err
	}
	defer db.Close()
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	seen := map[[2]string]bool{}
	for _, p := range parts {
		key := [2]string{p.Provider, p.SKU}
		if seen[key] {
			return failure(2, "duplicate provider/SKU"), nil
		}
		seen[key] = true
		var previous string
		err = tx.QueryRowContext(ctx, "SELECT fetched FROM parts WHERE provider=? AND sku=?", p.Provider, p.SKU).Scan(&previous)
		if err != nil && err != sql.ErrNoRows {
			return nil, err
		}
		if previous != "" {
			old, _ := time.Parse(time.RFC3339, previous)
			fresh, _ := time.Parse(time.RFC3339, p.FetchedAt)
			if fresh.Before(old) {
				return failure(4, "older catalog observation"), nil
			}
		}
		b, _ := json.Marshal(p)
		_, err = tx.ExecContext(ctx, `INSERT INTO parts VALUES(?,?,?,?,?,?,?) ON CONFLICT(provider,sku) DO UPDATE SET manufacturer=excluded.manufacturer,mpn=excluded.mpn,package=excluded.package,fetched=excluded.fetched,payload=excluded.payload`, p.Provider, p.SKU, p.Manufacturer, p.MPN, p.Package, p.FetchedAt, string(b))
		if err != nil {
			return nil, err
		}
	}
	if err = tx.Commit(); err != nil {
		return nil, err
	}
	return success(obj{"imported": len(parts), "database": path}), nil
}
func catalogItems(ctx context.Context, path, filter, provider, sku string, limit, offset int) ([]catalogPart, error) {
	items, _, err := catalogPage(ctx, path, filter, provider, sku, limit, offset, false)
	return items, err
}
func catalogPage(ctx context.Context, path, filter, provider, sku string, limit, offset int, count bool) ([]catalogPart, int, error) {
	if limit < 1 || limit > 500 || offset < 0 {
		return nil, 0, errors.New("limit 1–500 and nonnegative offset required")
	}
	db, err := openCatalog(ctx, path)
	if err != nil {
		return nil, 0, err
	}
	defer db.Close()
	tx, err := db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return nil, 0, err
	}
	defer tx.Rollback()
	predicate := ` WHERE (?='' OR provider=?) AND (?='' OR sku=?) AND (?='' OR instr(lower(manufacturer||' '||mpn||' '||sku||' '||package),lower(?))>0)`
	args := []any{provider, provider, sku, sku, filter, filter}
	total := 0
	if count {
		if err = tx.QueryRowContext(ctx, "SELECT COUNT(*) FROM parts"+predicate, args...).Scan(&total); err != nil {
			return nil, 0, err
		}
	}
	rows, err := tx.QueryContext(ctx, "SELECT payload FROM parts"+predicate+" ORDER BY provider,sku LIMIT ? OFFSET ?", append(args, limit, offset)...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()
	items := []catalogPart{}
	for rows.Next() {
		var b string
		if err = rows.Scan(&b); err != nil {
			return nil, 0, err
		}
		var p catalogPart
		if err = json.Unmarshal([]byte(b), &p); err != nil {
			return nil, 0, err
		}
		items = append(items, p)
	}
	return items, total, rows.Err()
}
