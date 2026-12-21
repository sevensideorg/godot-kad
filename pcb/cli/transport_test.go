package main

import (
	"bufio"
	"io"
	"net"
	"testing"
	"time"
)

func TestSessionProcessingWindow(t *testing.T) {
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()
	client.SetDeadline(time.Now().Add(3 * time.Second))
	done := make(chan error, 1)
	go func() {
		done <- serveClient(server, 100*time.Millisecond, func(frame []byte) ([]byte, error) {
			if string(frame) != "request\n" {
				t.Error("incorrect request", string(frame))
			}
			time.Sleep(150 * time.Millisecond)
			return []byte("response\n"), nil
		})
	}()
	reader := bufio.NewReader(client)
	if line, e := reader.ReadString('\n'); e != nil || line != greeting {
		t.Fatal(line, e)
	}
	if _, e := io.WriteString(client, "request\n"); e != nil {
		t.Fatal(e)
	}
	if line, e := reader.ReadString('\n'); e != nil || line != "response\n" {
		t.Fatal("native processing consumed response window", line, e)
	}
	if e := <-done; e != nil {
		t.Fatal(e)
	}
}

func TestSessionIncompleteRequest(t *testing.T) {
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()
	client.SetDeadline(time.Now().Add(time.Second))
	done := make(chan error, 1)
	go func() {
		done <- serveClient(server, 50*time.Millisecond, func([]byte) ([]byte, error) { t.Error("incomplete frame reached core"); return nil, nil })
	}()
	if _, e := bufio.NewReader(client).ReadString('\n'); e != nil {
		t.Fatal(e)
	}
	if _, e := io.WriteString(client, "partial"); e != nil {
		t.Fatal(e)
	}
	if e, ok := (<-done).(net.Error); !ok || !e.Timeout() {
		t.Fatal("request window not enforced", e)
	}
}
