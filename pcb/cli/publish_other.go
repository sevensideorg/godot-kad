//go:build !windows && !linux

package main

import "errors"

func publishDir(from, to string) error {
	return errors.New("safe export publication requires Windows or Linux")
}
