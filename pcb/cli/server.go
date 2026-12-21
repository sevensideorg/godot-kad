package main

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

const maxFrame = 64 << 20

func stateDir() (string, error) {
	if dir := os.Getenv("PCB_STATE_DIR"); dir != "" {
		return filepath.Abs(dir)
	}
	dir, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "pcb-studio", "sessions"), nil
}
func corePath() string {
	exe, _ := os.Executable()
	path := filepath.Join(filepath.Dir(exe), "pcb-core")
	if runtime.GOOS == "windows" {
		path += ".exe"
	}
	return path
}

// Verify that a broker has accepted the connection before sending any operation.
// On an incomplete handshake it is safe to reconnect: no command has been sent.
// Authored part validation requires matching shared copper checks.
const greeting = "PCB/24\n"

var errBrokerVersion = errors.New("incompatible PCB Studio session. Close older clients and wait 15 minutes for the old broker to exit")

func ready(ctx context.Context, dir string) (net.Conn, error) {
	conn, err := dial(ctx, dir)
	if err != nil {
		return nil, err
	}
	deadline := time.Now().Add(750 * time.Millisecond)
	if d, ok := ctx.Deadline(); ok && d.Before(deadline) {
		deadline = d
	}
	conn.SetReadDeadline(deadline)
	header := make([]byte, len(greeting))
	_, err = io.ReadFull(conn, header)
	if err != nil || string(header) != greeting {
		conn.Close()
		if err == nil {
			return nil, errBrokerVersion
		}
		return nil, errors.New("broker handshake failed")
	}
	conn.SetReadDeadline(time.Time{})
	return conn, nil
}
func connect(ctx context.Context) (net.Conn, error) {
	dir, err := stateDir()
	if err != nil {
		return nil, err
	}
	conn, err := ready(ctx, dir)
	if err == nil || errors.Is(err, errBrokerVersion) {
		return conn, err
	}
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if _, err = os.Stat(corePath()); err != nil {
		return nil, err
	}
	exe, err := os.Executable()
	if err != nil {
		return nil, err
	}
	cmd := exec.Command(exe, "serve")
	detach(cmd)
	if err = cmd.Start(); err != nil {
		return nil, err
	}
	cmd.Process.Release()
	for i := 0; i < 100; i++ {
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(30 * time.Millisecond):
		}
		conn, err = ready(ctx, dir)
		if err == nil {
			return conn, nil
		}
	}
	return nil, fmt.Errorf("core unavailable: %w", err)
}

// The local transport only frames requests. The C++ child owns all design state.
func serve() error {
	dir, err := stateDir()
	if err != nil {
		return err
	}
	if err = os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	listener, err := listen(dir)
	if err != nil {
		return err
	}
	defer listener.Close()
	cmd := exec.Command(corePath())
	cmd.Dir = dir
	in, err := cmd.StdinPipe()
	if err != nil {
		return err
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	if err = cmd.Start(); err != nil {
		return err
	}
	defer func() { in.Close(); cmd.Wait() }()
	reader := bufio.NewReader(out)
	var mu sync.Mutex
	// Reap the session when idle. The core checkpoints each accepted edit.
	timer := time.AfterFunc(15*time.Minute, func() { listener.Close() })
	defer timer.Stop()
	var clients sync.WaitGroup
	defer clients.Wait()
	for {
		c, err := listener.Accept()
		if err != nil {
			return err
		}
		clients.Add(1)
		go func(c net.Conn) {
			defer clients.Done()
			defer c.Close()
			serveClient(c, time.Minute, func(frame []byte) ([]byte, error) {
				timer.Reset(15 * time.Minute)
				mu.Lock()
				_, err := in.Write(frame)
				var data []byte
				if err == nil {
					data, err = reader.ReadBytes('\n')
				}
				mu.Unlock()
				if err != nil {
					listener.Close()
				}
				return data, err
			})
		}(c)
	}
}

// Bound transport reads and writes separately from native processing. A large
// plan may legitimately exceed the request-read window; the caller's context
// still controls how long it waits for the response.
func serveClient(c net.Conn, window time.Duration, exchange func([]byte) ([]byte, error)) error {
	c.SetDeadline(time.Now().Add(window))
	if _, err := io.WriteString(c, greeting); err != nil {
		return err
	}
	frame, err := bufio.NewReader(io.LimitReader(c, maxFrame)).ReadBytes('\n')
	if err != nil {
		return err
	}
	data, err := exchange(frame)
	if err != nil {
		return err
	}
	if err = c.SetWriteDeadline(time.Now().Add(window)); err != nil {
		return err
	}
	_, err = c.Write(data)
	return err
}

func call(ctx context.Context, board string, request obj) (obj, error) {
	request["apiVersion"] = "1"
	if board != "" {
		path, err := filepath.Abs(board)
		if err != nil {
			return nil, err
		}
		resolved, err := filepath.EvalSymlinks(path)
		if request["command"] == "recover" && os.IsNotExist(err) {
			var parent string
			parent, err = filepath.EvalSymlinks(filepath.Dir(path))
			resolved = filepath.Join(parent, filepath.Base(path))
		}
		path = resolved
		if err != nil {
			return nil, err
		}
		if !strings.EqualFold(filepath.Ext(path), ".kicad_pcb") {
			return nil, errors.New("expected a .kicad_pcb file")
		}
		request["board"] = path
		if runtime.GOOS == "windows" {
			path = strings.ToLower(path)
		}
		request["session"] = fmt.Sprintf("%x", sha256.Sum256([]byte(path)))
	}
	conn, err := connect(ctx)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()
	if end, ok := ctx.Deadline(); ok {
		conn.SetDeadline(end)
	}
	if err = json.NewEncoder(conn).Encode(request); err != nil {
		return nil, err
	}
	var result obj
	if err = json.NewDecoder(io.LimitReader(conn, maxFrame)).Decode(&result); err != nil {
		return nil, fmt.Errorf("session response: %w", err)
	}
	if result["apiVersion"] != "1" {
		return nil, errors.New("incompatible design core")
	}
	return result, nil
}

// One stdio connection per Godot window. Never invoke a shell or spawn a
// separate design process for interactive pointer events.
func bridge(board string) error {
	scanner := bufio.NewScanner(os.Stdin)
	scanner.Buffer(make([]byte, 4096), maxFrame)
	enc := json.NewEncoder(os.Stdout)
	for scanner.Scan() {
		var req obj
		if err := json.Unmarshal(scanner.Bytes(), &req); err != nil || req == nil {
			return errors.New("invalid request")
		}
		// Each background job uses a dedicated, single-request bridge. Closing its input
		// cancels the worker without interrupting the editing connection.
		if req["command"] == "refill" || req["command"] == "drc" || req["command"] == "export" || req["command"] == "models" || req["command"] == "plots" {
			limit := 90 * time.Second
			if req["command"] == "export" || req["command"] == "plots" || req["command"] == "models" {
				limit = 180 * time.Second
			}
			ctx, cancel := context.WithTimeout(context.Background(), limit)
			defer cancel()
			go func() { scanner.Scan(); cancel() }()
			var result obj
			var err error
			if req["command"] == "export" {
				result, err = runExport(ctx, board, req)
			} else if req["command"] == "models" || req["command"] == "plots" {
				result, err = runReview(ctx, board, req)
			} else if req["command"] == "refill" {
				result, err = runRefill(ctx, board, req)
			} else {
				result, err = runDRC(ctx, board, req)
			}
			if err != nil {
				result = failure(3, err.Error())
				if ctx.Err() != nil {
					result = failure(124, "Background job cancelled or timed out")
				}
			}
			if err = enc.Encode(result); err != nil {
				return err
			}
			// Wait for the GUI to consume the response and close stdin.
			<-ctx.Done()
			return nil
		}
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		var result obj
		var err error
		if req["command"] == "new" {
			result = newProject(ctx, req)
		} else if req["command"] == "recover" {
			path, _ := req["path"].(string)
			result, err = recoverBoard(ctx, path, req)
		} else if req["command"] == "openProject" {
			path, _ := req["path"].(string)
			var resolved string
			resolved, err = boardForProject(path)
			if err == nil && resolved == "" {
				err = errors.New("choose a board or project")
			}
			if err == nil {
				resolved, err = filepath.Abs(resolved)
			}
			if err == nil {
				result, err = call(ctx, resolved, obj{"command": "inspect"})
				if err == nil && result["ok"] == true {
					result["data"] = obj{"board": resolved}
				}
			}
		} else if req["command"] == "partPreview" {
			request, _ := req["spec"].(obj)
			result, err = authorPreview(ctx, request)
		} else if req["command"] == "partCreate" {
			request, _ := req["spec"].(obj)
			directory, _ := req["directory"].(string)
			base, _ := req["base"].(string)
			if directory == "" {
				directory = filepath.Dir(board)
			}
			result, err = partAuthor(ctx, request, base, directory)
		} else if req["command"] == "partInstall" {
			input, _ := req["input"].(string)
			directory, _ := req["directory"].(string)
			if directory == "" {
				directory = filepath.Dir(board)
			}
			result, err = authorCommand(ctx, "install", input, "", directory)
		} else if req["command"] == "partShow" {
			input, _ := req["input"].(string)
			result, err = authorCommand(ctx, "show", input, "", "")
		} else if req["command"] == "sync" {
			result, err = syncSheet(ctx, board, req)
		} else if req["command"] == "symbols" {
			result, err = symbolLibrary(ctx, req)
		} else if req["command"] == "library" {
			result, err = library(ctx, req)
		} else {
			loadSTEP := req["loadSTEP"] == true
			delete(req, "loadSTEP")
			result, err = call(ctx, board, req)
			if err == nil && req["command"] == "inspect" && result["ok"] == true {
				if data, _ := result["data"].(obj); data["footprints"] != nil {
					report := resolveView(ctx, board, data, loadSTEP)
					data["assetWarnings"] = report["warnings"]
				}
			}
		}
		cancel()
		if err != nil {
			result = failure(3, err.Error())
		}
		if err = enc.Encode(result); err != nil {
			return err
		}
	}
	return scanner.Err()
}
