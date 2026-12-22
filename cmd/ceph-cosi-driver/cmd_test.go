/*
Copyright 2026 The Ceph-COSI Authors.

Licensed under the Apache License, Version 2.0 (the "License");
You may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
*/

package main

import "testing"

func TestSocketPath(t *testing.T) {
	tests := []struct {
		name     string
		endpoint string
		want     string
		wantErr  bool
	}{
		{"default", "unix:///var/lib/cosi/cosi.sock", "/var/lib/cosi/cosi.sock", false},
		{"tcp not supported", "tcp://0.0.0.0:9000", "", true},
		{"http not supported", "http://localhost:9000", "", true},
		{"missing scheme", "/var/lib/cosi/cosi.sock", "", true},
		{"relative path", "unix://cosi.sock", "", true},
		{"invalid url", "unix://%zz", "", true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got, err := socketPath(tt.endpoint)
			if (err != nil) != tt.wantErr {
				t.Fatalf("socketPath(%q) error = %v, wantErr %v", tt.endpoint, err, tt.wantErr)
			}
			if got != tt.want {
				t.Errorf("socketPath(%q) = %q, want %q", tt.endpoint, got, tt.want)
			}
		})
	}
}
