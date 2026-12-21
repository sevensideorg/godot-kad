package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"time"

	"github.com/spf13/cobra"
)

func addSupplyCommands(root *cobra.Command, board *string, timeout *time.Duration, result *obj) {
	finish := func(cmd *cobra.Command, fn func(context.Context) (obj, error)) error {
		ctx, cancel := context.WithTimeout(cmd.Context(), *timeout)
		defer cancel()
		r, err := fn(ctx)
		if err != nil {
			r = failure(3, err.Error())
			if ctx.Err() != nil {
				r = failure(124, "catalog operation timed out")
			}
		}
		*result = r
		return nil
	}
	for _, group := range []string{"catalog", "sourcing", "part"} {
		parent := &cobra.Command{Use: group, Short: map[string]string{"catalog": "Local parts and supplier offers", "sourcing": "Revision-bound supplier selections and assembly checks", "part": "Create, revise, inspect and import versioned CAD parts"}[group]}
		var db string
		parent.PersistentFlags().StringVar(&db, "db", catalogPath(), "local SQLite catalog")
		names := map[string][]string{"catalog": {"import", "search", "show", "refresh"}, "sourcing": {"plan", "apply", "check", "suggest", "optimize"}, "part": {"import", "create", "preview", "revise", "show", "install"}}[group]
		for _, name := range names {
			cmd := &cobra.Command{Use: name, Args: cobra.NoArgs}
			if group == "sourcing" && name != "suggest" && name != "optimize" {
				cmd.Args = cobra.MaximumNArgs(1)
			}
			var input, filter, provider, sku, output, service, from string
			var limit, offset, revision, boards, spares int
			f := cmd.Flags()
			if group == "part" || name == "import" || name == "refresh" || name == "plan" || name == "apply" || (name == "suggest" || name == "optimize") {
				f.StringVar(&input, "input", "", "JSON/CSV file, or - for JSON stdin")
			}
			if name == "search" || name == "show" {
				f.StringVar(&filter, "filter", "", "substring of manufacturer, MPN, SKU or package")
				f.StringVar(&provider, "provider", "", "exact provider")
				f.StringVar(&sku, "sku", "", "exact supplier SKU")
				f.IntVar(&limit, "limit", 100, "page size 1–500")
				f.IntVar(&offset, "offset", 0, "zero-based row offset")
			}
			if group == "part" && name != "preview" && name != "show" || name == "plan" {
				f.StringVar(&output, "output", "", "new plan file or CAD library directory")
			}
			if group == "sourcing" && name != "suggest" && name != "optimize" {
				f.IntVar(&revision, "revision", -1, "expected board revision")
			} else {
				revision = -1
			}
			if name == "check" {
				f.StringVar(&service, "service", "standard", "assembly service")
				f.IntVar(&boards, "boards", 1, "board quantity")
				f.IntVar(&spares, "spares", 0, "extra pieces per distinct SKU")
			}
			if group == "part" || name == "import" || name == "apply" || name == "plan" || (name == "suggest" || name == "optimize") {
				cmd.MarkFlagRequired("input")
			}
			if group == "part" && name != "preview" && name != "show" {
				cmd.MarkFlagRequired("output")
			}
			if group == "sourcing" && name != "suggest" && name != "optimize" {
				if name == "plan" || name == "apply" {
					cmd.MarkFlagRequired("revision")
				}
			}
			if group == "part" && name == "revise" {
				f.StringVar(&from, "from", "", "source authored cad.json")
				cmd.MarkFlagRequired("from")
			}
			cmd.RunE = func(cmd *cobra.Command, args []string) error {
				if group == "sourcing" && name != "suggest" && name != "optimize" {
					if err := boardArguments(args, board, nil); err != nil {
						return err
					}
					if *board == "" {
						return errors.New("--board is required")
					}
				}
				if *timeout <= 0 || cmd.Flags().Changed("revision") && revision < 0 {
					return errors.New("positive timeout and nonnegative revision required")
				}
				return finish(cmd, func(ctx context.Context) (obj, error) {
					var rev any
					if revision >= 0 {
						rev = revision
					}
					if group == "catalog" {
						switch name {
						case "import", "refresh":
							if input == "" {
								return failure(3, "live API adapter unavailable: use --input with an authorized provider export"), nil
							}
							return importCatalog(ctx, db, input)
						case "search", "show":
							if name == "show" && (provider == "" || sku == "") {
								return failure(2, "show needs --provider and --sku"), nil
							}
							brief, _ := cmd.Flags().GetBool("brief")
							parts, total, err := catalogPage(ctx, db, filter, provider, sku, limit, offset, brief)
							if name == "show" && len(parts) == 0 && err == nil {
								return failure(5, "part not found"), nil
							}
							data := obj{"items": parts, "offset": offset, "limit": limit}
							if brief {
								data["total"] = total
							}
							return success(data), err
						}
					}
					if group == "part" {
						if name != "import" {
							return authorCommand(ctx, name, input, from, output)
						}
						return importPart(ctx, input, output)
					}
					switch name {
					case "optimize":
						return optimizeBOM(ctx, db, input)
					case "suggest":
						return suggestParts(ctx, db, input)
					case "check":
						return sourcingCheck(ctx, *board, db, rev, boards, spares, service)
					case "plan", "apply":
						r, err := supplyPlan(ctx, *board, db, input, rev, name == "apply")
						if err == nil && r["ok"] == true && output != "" {
							file, e := os.OpenFile(output, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
							if e != nil {
								return nil, e
							}
							file.Close()
							if e = writeJSON(output, r["data"]); e != nil {
								return nil, e
							}
						}
						return r, err
					}
					return nil, errors.New("unsupported sourcing operation")
				})
			}
			parent.AddCommand(cmd)
		}
		root.AddCommand(parent)
	}
}

type partConstraint struct {
	Min  *float64 `json:"min"`
	Max  *float64 `json:"max"`
	Unit string   `json:"unit"`
}

func suggestParts(ctx context.Context, db, input string) (obj, error) {
	req, err := inputFile(input)
	if err != nil {
		return failure(2, err.Error()), nil
	}
	b, _ := json.Marshal(req)
	var criteria struct {
		Provider, Package, Currency, Service string
		Quantity                             int
		Constraints                          map[string]partConstraint
	}
	if err = json.Unmarshal(b, &criteria); err != nil {
		return failure(2, err.Error()), nil
	}
	if criteria.Quantity < 1 || criteria.Quantity > 1000000 || len(criteria.Constraints) == 0 {
		return failure(2, "specify quantity and electrical constraints"), nil
	}
	if err = validateConstraints(criteria.Constraints); err != nil {
		return failure(2, err.Error()), nil
	}
	dbh, err := openCatalog(ctx, db)
	if err != nil {
		return nil, err
	}
	defer dbh.Close()
	rows, err := dbh.QueryContext(ctx, "SELECT payload FROM parts WHERE (?='' OR provider=?) ORDER BY provider,sku", criteria.Provider, criteria.Provider)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	candidates := []obj{}
	for rows.Next() {
		var raw string
		if err = rows.Scan(&raw); err != nil {
			return nil, err
		}
		var p catalogPart
		if err = json.Unmarshal([]byte(raw), &p); err != nil {
			return nil, err
		}
		if criteria.Package != "" && p.Package != criteria.Package || criteria.Currency != "" && p.Currency != criteria.Currency {
			continue
		}
		if !matchesConstraints(p, criteria.Constraints) || p.Rights.CommercialUse != "allowed" {
			continue
		}
		issues := []string{}
		expiry, _ := time.Parse(time.RFC3339, p.ValidUntil)
		if !time.Now().Before(expiry) {
			issues = append(issues, "expired")
		}
		if p.Provider != "jlcpcb" || p.Assembly == nil || !*p.Assembly || p.Service != criteria.Service {
			issues = append(issues, "assembly eligibility unconfirmed or incompatible")
		}
		n, cost, known := offerCost(p, criteria.Quantity)
		if p.Stock == nil || *p.Stock < n {
			issues = append(issues, "stock unknown or insufficient")
		}
		if !known {
			issues = append(issues, "price unknown")
		}
		candidates = append(candidates, obj{"part": p, "orderQuantity": n, "costMicros": cost, "costKnown": known, "issues": issues, "reason": "matches supplied electrical ranges; pin compatibility requires review"})
	}
	rank := func(v obj) string {
		p := v["part"].(catalogPart)
		priority := 2
		if p.Class == "basic" {
			priority = 0
		} else if p.Class == "promotional" {
			priority = 1
		}
		return fmt.Sprintf("%06d/%d/%s/%020d/%s/%s", len(v["issues"].([]string)), priority, p.Currency, v["costMicros"].(int64), p.Provider, p.SKU)
	}
	sort.SliceStable(candidates, func(i, j int) bool { return rank(candidates[i]) < rank(candidates[j]) })
	return success(obj{"candidates": candidates, "constraints": criteria.Constraints, "pinCompatibility": "unchecked"}), rows.Err()
}

func absoluteInput(input, child string) string {
	if filepath.IsAbs(child) {
		return child
	}
	return filepath.Join(filepath.Dir(input), child)
}

func validateConstraints(constraints map[string]partConstraint) error {
	for _, c := range constraints {
		if c.Min == nil && c.Max == nil || c.Min != nil && c.Max != nil && *c.Min > *c.Max {
			return errors.New("invalid specification range")
		}
		if _, _, err := unitValue(partValue{Unit: c.Unit}); err != nil {
			return err
		}
		for _, n := range []*float64{c.Min, c.Max} {
			if n != nil {
				if _, _, err := unitValue(partValue{Value: *n, Unit: c.Unit}); err != nil {
					return err
				}
			}
		}
	}
	return nil
}
func matchesConstraints(p catalogPart, constraints map[string]partConstraint) bool {
	for key, c := range constraints {
		v, ok := p.Parameters[key]
		if !ok {
			return false
		}
		actual, unit, e := unitValue(v)
		scale, want, err := unitValue(partValue{Value: 1, Unit: c.Unit})
		if e != nil || err != nil || unit != want || c.Min != nil && actual < *c.Min*scale || c.Max != nil && actual > *c.Max*scale {
			return false
		}
	}
	return true
}
