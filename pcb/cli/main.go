package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"os"
	"os/signal"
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
	root := &cobra.Command{Use: "pcb", Short: "PCB Studio native design client", SilenceUsage: true, SilenceErrors: true}
	root.SetArgs(args)
	flags := root.PersistentFlags()
	flags.BoolVar(&machine, "json", false, "emit JSON")
	flags.BoolVar(&nonInteractive, "non-interactive", false, "never prompt")
	flags.DurationVar(&timeout, "timeout", 10*time.Second, "request deadline")
	flags.StringVar(&board, "board", "", "KiCad .kicad_pcb or matching .kicad_pro path")
	for _, name := range []string{"version", "schema", "doctor", "new", "library", "symbols", "inspect", "erc", "schematic", "sync", "query", "models", "plots", "refill", "drc", "export", "plan", "diff", "apply", "history", "undo", "redo", "save", "recover"} {
		command := &cobra.Command{Use: name, Args: cobra.NoArgs}
		var input, output, tx, filter, itemType, engine, clearance, format, directory, packageName string
		var projectName, width, height, thickness string
		var includeDRC, keepExtra, previous bool
		var revision, limit, offset, layers int
		f := command.Flags()
		switch name {
		case "recover":
			command.Short = "Recover a checkpoint to a new KiCad board without changing the original"
			f.StringVar(&output, "output", "", "new .kicad_pcb path")
			command.MarkFlagRequired("output")
			f.BoolVar(&previous, "previous", false, "recover the preceding checkpoint")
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
			command.Short = "List built-in symbols or read single-unit KiCad symbols"
			f.StringVar(&input, "input", "", "KiCad .kicad_sym file")
		case "library":
			f.StringVar(&directory, "library-dir", "", "KiCad .pretty directory or library root")
			f.StringVar(&packageName, "package", "", "preview a Library:Footprint")
			f.StringVar(&filter, "filter", "", "case-insensitive search terms")
			f.IntVar(&offset, "offset", 0, "first match")
			f.IntVar(&limit, "limit", 100, "page size")
		case "query":
			f.StringVar(&itemType, "type", "footprints", "footprints, pads, nets, segments, vias, zones, mechanical or silk")
			f.StringVar(&filter, "filter", "", "reference, value, net name, layer or ID substring")
			f.IntVar(&offset, "offset", 0, "first match")
			f.IntVar(&limit, "limit", 100, "page size")
		}
		command.RunE = func(cmd *cobra.Command, args []string) error {
			if timeout <= 0 {
				return errors.New("timeout must be positive")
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
			if name != "doctor" && name != "schema" && name != "library" && name != "symbols" && board == "" {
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
			if name == "sync" || name == "symbols" {
				req["input"], req["directory"] = input, directory
				if keepExtra {
					req["keepExtra"] = true
				}
			} else if input != "" {
				val, err := inputFile(input)
				if err != nil {
					return err
				}
				if name == "plan" {
					var id [16]byte
					if _, err = rand.Read(id[:]); err != nil {
						return err
					}
					val["transaction"] = hex.EncodeToString(id[:])
					// Persist the generated IDs in the plan, so diff, retries and undo use the same objects.
					ops, _ := val["operations"].([]any)
					var catalogIndex catalog
					for _, entry := range ops {
						op, _ := entry.(obj)
						switch op["op"] {
						case "setSheet", "addTrack", "addVia", "addZone", "setOutline", "addHole", "addSilk", "addCutout", "addFootprint", "duplicateFootprint", "replaceFootprint":
						default:
							continue
						}
						if (op["op"] == "addFootprint" || op["op"] == "replaceFootprint") && op["module"] == nil {
							if catalogIndex == nil {
								catalogIndex, err = scanLibrary(directory)
								if err != nil {
									return err
								}
							}
							key, _ := op["package"].(string)
							op["module"], err = catalogIndex.module(key)
							if err != nil {
								return err
							}
						}
						if _, exists := op["id"]; !exists && op["op"] != "replaceFootprint" {
							if _, err := rand.Read(id[:]); err != nil {
								return err
							}
							id[6] = (id[6] & 15) | 64
							id[8] = (id[8] & 63) | 128
							h := hex.EncodeToString(id[:])
							op["id"] = h[:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
						}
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
			if (name == "drc" || name == "refill") && !cmd.Flags().Changed("timeout") {
				timeout = 90 * time.Second
			}
			if (name == "export" || name == "plots" || name == "models") && !cmd.Flags().Changed("timeout") {
				timeout = 180 * time.Second
			}
			ctx, cancel := context.WithTimeout(cmd.Context(), timeout)
			defer cancel()
			var err error
			if name == "symbols" {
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
				result, err = runExport(ctx, board, req)
			} else {
				result, err = call(ctx, board, req)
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
				if name == "doctor" {
					data := result["data"].(obj)
					info := probeKiCad(ctx)
					info["exports"] = probeExports(ctx, info)
					data["kicadCli"] = info
					data["fullDrc"] = info["drc"]
					data["corePath"] = corePath()
					data["zonePython"] = zonePython()
				}
				if (name == "plan" || name == "sync") && output != "" && result["data"].(obj)["plan"] != nil {
					f, err := os.OpenFile(output, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
					if err != nil {
						return err
					}
					err = json.NewEncoder(f).Encode(result["data"].(obj)["plan"])
					closeErr := f.Close()
					if err != nil {
						return err
					}
					return closeErr
				}
			}
			return nil
		}
		root.AddCommand(command)
	}
	root.AddCommand(&cobra.Command{Use: "serve", Hidden: true, Args: cobra.NoArgs, RunE: func(*cobra.Command, []string) error { return serve() }})
	root.AddCommand(&cobra.Command{Use: "bridge", Hidden: true, Args: cobra.NoArgs, RunE: func(*cobra.Command, []string) error { return bridge(board) }})
	if err := root.ExecuteContext(ctx); err != nil {
		result = failure(2, err.Error())
	}
	if result == nil {
		return 0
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
