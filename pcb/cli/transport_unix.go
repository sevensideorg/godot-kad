//go:build !windows

package main

import (
	"context"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
)

func address(dir string) string { return filepath.Join(dir, "v1-ready.sock") }
func dial(ctx context.Context, dir string) (net.Conn, error) {
	return new(net.Dialer).DialContext(ctx, "unix", address(dir))
}
func detach(c *exec.Cmd) { c.SysProcAttr = &syscall.SysProcAttr{Setsid: true} }
func listen(dir string) (net.Listener, error) {
	// Hold the lock for the broker's lifetime, including stale socket removal.
	f, err := os.OpenFile(address(dir)+".lock", os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, err
	}
	if err = syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		f.Close()
		return nil, err
	}
	os.Remove(address(dir))
	l, err := net.Listen("unix", address(dir))
	if err != nil {
		f.Close()
		return nil, err
	}
	return &lockedListener{l, f}, nil
}

type lockedListener struct {
	net.Listener
	lock *os.File
}

func (l *lockedListener) Close() error { err := l.Listener.Close(); l.lock.Close(); return err }
