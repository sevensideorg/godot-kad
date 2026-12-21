package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"time"

	"github.com/spf13/cobra"
)

type obj = map[string]any

func failure(code int, msg string) obj {
	return obj{"apiVersion": "1", "ok": false, "revision": nil, "data": nil, "errors": []obj{{"code": code, "message": msg}}}
}
func codeOf(result obj) int {
	if result["ok"] == true {
		return 0
	}
	data, _ := json.Marshal(result["errors"])
	var fields []struct{ Code int }
	if json.Unmarshal(data, &fields) == nil && len(fields) > 0 {
		return fields[0].Code
	}
	return 1
}
func inputFile(path string) (obj, error) {
	var r io.Reader = os.Stdin
	if path != "-" {
		f, err := os.Open(path)
		if err != nil {
			return nil, err
		}
		defer f.Close()
		r = f
	}
	data, err := io.ReadAll(io.LimitReader(r, maxFrame))
	if err != nil {
		return nil, err
	}
	var v obj
	if err = json.Unmarshal(data, &v); err != nil || v == nil {
		return nil, errors.New("expected a JSON object")
	}
	return v, nil
}

func execute(ctx context.Context, args []string) int {
	var machine, nonInteractive bool
	var board string
	var timeout time.Duration
	var result obj
	outputMode := &commandOutput{}
	defer outputMode.close()
	root := &cobra.Command{Use: "pcb", Short: "PCB Studio native design client", SilenceUsage: true, SilenceErrors: true}
	root.PersistentPreRunE = outputMode.prepare
	root.SetArgs(args)
	flags := root.PersistentFlags()
	flags.BoolVar(&machine, "json", false, "emit JSON")
	flags.BoolVar(&nonInteractive, "non-interactive", false, "never prompt")
	flags.DurationVar(&timeout, "timeout", 10*time.Second, "request deadline")
	flags.StringVar(&board, "board", "", "KiCad .kicad_pcb or matching .kicad_pro path")
	flags.BoolVar(&outputMode.Brief, "brief", false, "emit a concise JSON result")
	flags.StringVar(&outputMode.Report, "report", "", "write complete JSON to a new report file")
	for _, name := range []string{"version", "schema", "doctor", "new", "library", "symbols", "inspect", "status", "get", "erc", "verify", "render", "asset", "resolve", "schematic", "sync", "query", "models", "plots", "refill", "drc", "export", "plan", "diff", "apply", "history", "undo", "redo", "save", "recover"} {
		command := &cobra.Command{Use: name, Args: cobra.NoArgs}
		if boardCommand(name) {
			command.Args = cobra.MaximumNArgs(1)
		}
		var input, output, tx, filter, itemType, engine, clearance, format, directory, packageName string
		var projectName, width, height, thickness string
		var view, focus, angle, sheet, asset, profile, supplyDB, service, backend string
		var imageWidth, imageHeight int
		var target string
		var pads bool
		var boards, spares int
		var includeDRC, keepExtra, previous bool
		var revision, limit, offset, layers int
		f := command.Flags()
		switch name {
		case "status", "get":
			command.Short = "Read lightweight current session state"
			f.IntVar(&revision, "revision", -1, "require this revision")
			if name == "get" {
				command.Use = "get [BOARD] [REFERENCE_OR_UUID]"
				command.Args = cobra.MaximumNArgs(2)
				f.StringVar(&target, "target", "", "exact footprint reference or UUID")
				f.BoolVar(&pads, "pads", false, "include pad details")
			}
		case "recover":
			command.Short = "Recover a checkpoint to a new KiCad board without changing the original"
			f.StringVar(&output, "output", "", "new .kicad_pcb path")
			command.MarkFlagRequired("output")
			f.BoolVar(&previous, "previous", false, "recover the preceding checkpoint")
		case "asset":
			command.Short = "Build a versioned project part from dimensions, photo measurements or STEP"
			f.StringVar(&input, "input", "", "part specification JSON")
			f.StringVar(&directory, "directory", "", "project directory containing assets/parts")
			command.MarkFlagRequired("input")
			command.MarkFlagRequired("directory")
		case "resolve":
			command.Short = "Match project parts to footprint geometry and BOM identity"
			f.IntVar(&revision, "revision", -1, "require this revision")
		case "verify", "render":
			f.IntVar(&revision, "revision", -1, "require this revision")
			if name == "verify" {
				command.Short = "Compare terminals, values and catalogue ratings with independent intent"
				f.StringVar(&input, "input", "", "intent JSON file or - for stdin")
				f.StringVar(&supplyDB, "db", catalogPath(), "catalogue for revision-bound rating verification")
				command.MarkFlagRequired("input")
			} else {
				command.Short = "Render a read-only snapshot to PNG or SVG"
				command.Aliases = []string{"shot"}
				command.Example = "  pcb shot design.kicad_pcb\n  pcb shot design.kicad_pcb --view schematic --focus U1"
				f.StringVar(&backend, "backend", "auto", "auto, software (2D, no Godot) or godot")
				f.IntVar(&imageWidth, "width", 1440, "image width in pixels (128..4096)")
				f.IntVar(&imageHeight, "height", 900, "image height in pixels (128..4096)")
				f.StringVar(&view, "view", "pcb", "pcb, schematic, 3d or part")
				f.StringVar(&asset, "asset", "", "part.json to preview in part view")
				f.StringVar(&focus, "focus", "", "exact component reference or UUID")
				f.StringVar(&sheet, "sheet", "", "schematic sheet UUID (default root or focused symbol's sheet)")
				f.StringVar(&angle, "angle", "", "3d view: iso, top, bottom, front, back, left, right")
				f.StringVar(&output, "output", "", "new .png/.svg path (required for render; shot defaults to a temporary PNG)")
			}
		case "models", "plots":
			f.IntVar(&revision, "revision", -1, "require this revision")
			if name == "models" {
				command.Short = "Load STEP geometry and check part interference"
			} else {
				command.Short = "Overlay Gerbers and drills and verify fabrication export"
				f.StringVar(&directory, "directory", "", "Gerber output directory")
				command.MarkFlagRequired("directory")
			}
		case "erc":
			command.Short = "Check schematic connections and pin conflicts"
		case "schematic":
			command.Short = "Inspect schematic symbols, pins and logical nets"
			f.StringVar(&filter, "filter", "", "reference, value or UUID substring")
			f.StringVar(&sheet, "sheet", "", "exact schematic sheet UUID")
			f.IntVar(&offset, "offset", 0, "first symbol")
			f.IntVar(&limit, "limit", 100, "page size (brief default 20)")
		case "new":
			command.Short = "Create a KiCad 9 project with a blank board"
			f.StringVar(&projectName, "name", "", "project name and new folder name")
			command.MarkFlagRequired("name")
			f.StringVar(&directory, "directory", ".", "existing parent directory")
			f.StringVar(&width, "width", "80mm", "board width")
			f.StringVar(&height, "height", "50mm", "board height")
			f.IntVar(&layers, "layers", 2, "copper layers (2, 4, 6 or 8)")
			f.StringVar(&thickness, "thickness", "1.6mm", "board thickness")
		case "sync", "plan", "diff", "apply":
			revision = -1
			f.StringVar(&input, "input", "", "JSON path or - for stdin, .kicad_sch for sync")
			command.MarkFlagRequired("input")
			if name == "sync" {
				command.Short = "Preview part additions, removals and pin changes from a KiCad schematic"
				f.BoolVar(&keepExtra, "keep-extra", false, "keep board parts missing from the schematic")
				f.StringVar(&output, "output", "", "write a reviewable plan when changes exist")
			}
			f.StringVar(&directory, "library-dir", "", "KiCad .pretty directory or library root")
			if name == "plan" {
				f.IntVar(&revision, "revision", -1, "expected base revision, optionally supplied in the input JSON")
				f.StringVar(&output, "output", "", "write an applicable plan to a new file")
			}
		case "undo", "redo", "save", "refill":
			f.IntVar(&revision, "revision", -1, "expected current revision")
			command.MarkFlagRequired("revision")
			if name == "undo" || name == "redo" {
				f.StringVar(&tx, "transaction", "", "target transaction ID")
				command.MarkFlagRequired("transaction")
			}
		case "export":
			f.StringVar(&profile, "profile", "", "jlcpcb assembly export")
			f.StringVar(&supplyDB, "db", catalogPath(), "local supplier catalog")
			f.StringVar(&service, "service", "standard", "assembly service")
			f.IntVar(&boards, "boards", 1, "board quantity")
			f.IntVar(&spares, "spares", 0, "extra pieces per SKU")
			f.StringVar(&output, "output", "", "new directory for generated files")
			command.MarkFlagRequired("output")
			f.StringVar(&format, "format", "gerber,drill,step", "choose gerber,drill,step (board only),bom,pos,schematic")
			f.BoolVar(&includeDRC, "drc", false, "include a KiCad DRC report from the same snapshot")
			f.IntVar(&revision, "revision", -1, "require this revision")
		case "drc":
			f.StringVar(&engine, "engine", "internal", "internal or kicad (KiCad 9 project rules)")
			f.StringVar(&clearance, "clearance", "", "minimum copper gap for internal checks (default 0.2mm)")
			f.IntVar(&revision, "revision", -1, "require this revision")
		case "symbols":
			command.Short = "List built-in symbols or read resolved multi-unit KiCad symbols"
			f.StringVar(&input, "input", "", "KiCad .kicad_sym file")
			f.StringVar(&filter, "filter", "", "symbol name substring")
			f.IntVar(&offset, "offset", 0, "first symbol")
			f.IntVar(&limit, "limit", 100, "page size (brief default 20)")
		case "library":
			f.StringVar(&directory, "library-dir", "", "KiCad .pretty directory or library root")
			f.StringVar(&packageName, "package", "", "preview a Library:Footprint")
			f.StringVar(&filter, "filter", "", "case-insensitive search terms")
			f.IntVar(&offset, "offset", 0, "first match")
			f.IntVar(&limit, "limit", 100, "page size")
		case "query":
			f.StringVar(&itemType, "type", "footprints", "footprints, pads, nets, segments, arcs, vias, zones, mechanical or silk")
			f.StringVar(&filter, "filter", "", "reference, value, net name, layer or ID substring")
			f.IntVar(&offset, "offset", 0, "first match")
			f.IntVar(&limit, "limit", 100, "page size")
		}
		command.RunE = func(cmd *cobra.Command, args []string) error {
			shot := name == "render" && cmd.CalledAs() == "shot"
			if boardCommand(name) {
				var pointer *string
				if name == "get" {
					pointer = &target
				}
				if err := boardArguments(args, &board, pointer); err != nil {
					return err
				}
			}
			if outputMode.Brief || name == "status" || name == "get" {
				machine = true
			}
			if outputMode.Brief && !cmd.Flags().Changed("limit") {
				limit = 20
			}
			if shot {
				machine = true
			} else if name == "render" && output == "" {
				return errors.New("--output is required for render")
			}
			if timeout <= 0 {
				return errors.New("timeout must be positive")
			}
			if cmd.Flags().Changed("revision") && revision < 0 {
				return errors.New("revision must be nonnegative")
			}
			if name == "version" {
				result = obj{"apiVersion": "1", "ok": true, "revision": nil, "data": obj{"cli": "0.0.1.0"}, "errors": []obj{}}
				return nil
			}
			if name == "new" {
				if board != "" {
					return errors.New("use --directory and --name for a new project")
				}
				ctx, cancel := context.WithTimeout(cmd.Context(), timeout)
				defer cancel()
				result = newProject(ctx, obj{"layers": layers, "name": projectName, "directory": directory, "width": width, "height": height, "thickness": thickness})
				return nil
			}
			if name != "doctor" && name != "schema" && name != "library" && name != "symbols" && name != "asset" && board == "" && !(name == "render" && asset != "") {
				return errors.New("--board is required")
			}
			if board != "" {
				resolved, err := boardForProject(board)
				if err != nil {
					result = failure(3, err.Error())
					return nil
				}
				board = resolved
			}
			req := obj{"command": name}
			if name == "query" && outputMode.Brief {
				req["viewMeta"] = true
			}
			if outputMode.Brief && outputMode.report == nil {
				req["brief"] = true
			}
			if name == "get" {
				req["target"], req["pads"] = target, pads
			}
			if (name == "schematic" || name == "symbols") && (outputMode.Brief || cmd.Flags().Changed("filter") || cmd.Flags().Changed("sheet") || cmd.Flags().Changed("limit") || cmd.Flags().Changed("offset")) {
				req["filter"], req["limit"], req["offset"] = filter, limit, offset
				if cmd.Flags().Changed("sheet") {
					req["sheet"] = sheet
				}
			}
			if name == "sync" || name == "symbols" {
				req["input"], req["directory"] = input, directory
				if keepExtra {
					req["keepExtra"] = true
				}
			} else if input != "" && name != "verify" && name != "asset" {
				val, err := inputFile(input)
				if err != nil {
					return err
				}
				if name == "plan" {
					var expected any
					if revision >= 0 {
						expected = revision
					}
					if err = preparePlan(val, expected, directory); err != nil {
						return err
					}
				}
				req["plan"] = val
			}
			if name == "query" {
				req["filter"] = filter
				req["type"] = itemType
				req["limit"] = limit
				req["offset"] = offset
			}
			if revision >= 0 {
				req["revision"] = revision
				req["transaction"] = tx
			}
			if (name == "drc" || name == "refill" || name == "render") && !cmd.Flags().Changed("timeout") {
				timeout = 90 * time.Second
			}
			if (name == "export" || name == "plots" || name == "models" || name == "asset") && !cmd.Flags().Changed("timeout") {
				timeout = 180 * time.Second
			}
			ctx, cancel := context.WithTimeout(cmd.Context(), timeout)
			defer cancel()
			var err error
			if name == "asset" {
				if board != "" {
					return errors.New("use --directory for project assets")
				}
				result, err = newAsset(ctx, directory, input)
			} else if name == "resolve" {
				result, err = resolveBoard(ctx, board, req["revision"])
			} else if name == "verify" {
				intent, issue := inputFile(input)
				if issue != nil {
					return issue
				}
				result, err = verifyBoard(ctx, board, req["revision"], intent, supplyDB)
			} else if name == "render" {
				if shot && output == "" {
					dir, issue := os.MkdirTemp("", "pcb-shot-")
					if issue != nil {
						return issue
					}
					output = filepath.Join(dir, "image.png")
					defer func() {
						if err != nil || result["ok"] != true {
							os.RemoveAll(dir)
						}
					}()
				}
				result, err = render(ctx, board, req["revision"], view, focus, angle, sheet, output, asset, backend, imageWidth, imageHeight)
				if shot && err == nil && result["ok"] == true {
					data := result["data"].(obj)
					result["data"] = obj{"path": data["path"], "view": data["view"], "warnings": data["warnings"]}
				}
			} else if name == "symbols" {
				result, err = symbolLibrary(ctx, req)
			} else if name == "library" {
				result, err = library(ctx, obj{"directory": directory, "package": packageName, "filter": filter, "limit": limit, "offset": offset})
			} else if name == "recover" {
				result, err = recoverBoard(ctx, board, obj{"output": output, "previous": previous})
			} else if name == "sync" {
				result, err = syncSheet(ctx, board, req)
			} else if name == "refill" {
				result, err = runRefill(ctx, board, req)
			} else if name == "drc" {
				req["engine"], req["clearance"] = engine, clearance
				result, err = runDRC(ctx, board, req)
			} else if name == "plots" || name == "models" {
				req["directory"] = directory
				result, err = runReview(ctx, board, req)
			} else if name == "export" {
				req["format"], req["output"], req["drc"] = format, output, includeDRC
				if profile == "jlcpcb" {
					if revision < 0 {
						return errors.New("jlcpcb profile requires --revision")
					}
					result, err = runJLCExport(ctx, board, req, supplyDB, boards, spares, service)
				} else if profile != "" {
					return errors.New("unknown export profile")
				} else {
					result, err = runExport(ctx, board, req)
				}
			} else {
				result, err = call(ctx, board, req)
			}
			if name == "get" && err == nil && result["ok"] == true {
				data := result["data"].(obj)
				if data["total"] != float64(1) {
					bad := failure(2, "get requires exactly one reference or UUID")
					candidates := []obj{}
					for _, item := range renderList(data["items"]) {
						candidates = append(candidates, pick(item, "id", "ref", "position", "layer", "locked"))
					}
					bad["revision"], bad["data"] = result["revision"], obj{"boardId": data["boardId"], "total": data["total"], "candidates": candidates}
					result = bad
				} else {
					data["item"] = data["items"].([]any)[0]
					delete(data, "items")
					delete(data, "total")
				}
			}
			if name == "apply" && outputMode.Brief && err == nil && result["ok"] == true {
				if plan, ok := req["plan"].(obj); ok {
					data := result["data"].(obj)
					data["transaction"], data["boardId"] = plan["transaction"], plan["boardId"]
				}
			}
			if err != nil {
				switch ctx.Err() {
				case context.Canceled:
					result = failure(130, "cancelled; check history before retrying changes")
				case context.DeadlineExceeded:
					result = failure(124, "deadline exceeded; check history before retrying changes")
				default:
					result = failure(3, err.Error())
				}
				return nil
			}
			if result["ok"] == true {
				if name == "schema" || name == "doctor" {
					data := result["data"].(obj)
					data["commands"] = append(data["commands"].([]any), "verify", "render", "shot", "resolve", "asset", "catalog", "sourcing", "part")
					data["renderViews"] = renderViews
					data["partAuthoring"] = obj{"version": 1, "commands": []string{"create", "preview", "revise", "show", "install"}, "units": "mm", "shapes": []string{"rect", "roundrect", "circle", "oval"}, "versioning": "immutable", "validation": "shared copper isolation and drill checks; manufacturing rules require KiCad"}
					data["supplierCatalog"] = obj{"storage": "sqlite", "version": 1, "providers": []string{"file", "lcsc", "jlcpcb"}, "live": false, "cadFormats": []string{"kicad", "easyeda-std-subset", "easyeda-pro-snapshot-subset", "easyeda-pro-legacy-subset", "easyeda-pro-zip-parts"}, "profiles": []string{"jlcpcb"}}
				}
				if name == "doctor" {
					data := result["data"].(obj)
					_, _, issue := renderer()
					data["rendererFound"] = issue == nil
					data["rendering"] = obj{"default2D": "software", "software2D": data["drawing2D"] != nil, "formats": []string{"png", "svg"}, "requiresDisplay": false, "requiresGodot": false, "godot": obj{"requiresDisplay": true, "views": renderViews, "formats": []string{"png"}}}
					data["stateDirectory"], _ = stateDir()
					info := probeKiCad(ctx)
					info["exports"] = probeExports(ctx, info)
					data["kicadCli"] = info
					data["fullDrc"] = info["drc"]
					data["corePath"] = corePath()
					data["zonePython"] = zonePython()
				}
				if (name == "plan" || name == "sync") && output != "" && result["data"].(obj)["plan"] != nil {
					return writeNewJSON(output, result["data"].(obj)["plan"])
				}
			}
			return nil
		}
		root.AddCommand(command)
	}
	addSupplyCommands(root, &board, &timeout, &result)
	root.AddCommand(&cobra.Command{Use: "serve", Hidden: true, Args: cobra.NoArgs, RunE: func(*cobra.Command, []string) error { return serve() }})
	root.AddCommand(&cobra.Command{Use: "bridge", Hidden: true, Args: cobra.NoArgs, RunE: func(*cobra.Command, []string) error { return bridge(board) }})
	if err := root.ExecuteContext(ctx); err != nil {
		code := 2
		if outputMode.failureCode != 0 {
			code = outputMode.failureCode
		}
		result = failure(code, err.Error())
	}
	if result == nil {
		return 0
	}
	result = outputMode.finish(result)
	if outputMode.Brief {
		machine = true
	}
	code := codeOf(result)
	for _, a := range args {
		if a == "--json" || strings.HasPrefix(a, "--json=true") {
			machine = true
		}
	}
	var out io.Writer = os.Stdout
	if !machine && code != 0 {
		out = os.Stderr
	}
	enc := json.NewEncoder(out)
	if !machine {
		enc.SetIndent("", "  ")
	}
	enc.Encode(result)
	return code
}
func main() {
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt)
	code := execute(ctx, os.Args[1:])
	cancel()
	os.Exit(code)
}
