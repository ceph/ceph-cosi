package s3client

import "testing"

func TestModifyBucketPolicy(t *testing.T) {
	policy := NewBucketPolicy(
		PolicyStatement{Sid: "existing", Effect: "Allow"},
		PolicyStatement{Sid: "other", Effect: "Deny"},
	)
	replacement := PolicyStatement{Sid: "existing", Effect: "Deny"}
	addition := PolicyStatement{Sid: "new", Effect: "Allow"}

	policy.ModifyBucketPolicy(replacement, addition)
	policy.ModifyBucketPolicy(replacement, addition)

	if len(policy.Statement) != 3 {
		t.Fatalf("expected three distinct statements, got %d: %+v", len(policy.Statement), policy.Statement)
	}
	if policy.Statement[0].Sid != "existing" || policy.Statement[0].Effect != "Deny" {
		t.Errorf("replacement not applied: %+v", policy.Statement[0])
	}
	if policy.Statement[1].Sid != "other" || policy.Statement[1].Effect != "Deny" {
		t.Errorf("unrelated statement changed: %+v", policy.Statement[1])
	}
	if policy.Statement[2].Sid != "new" || policy.Statement[2].Effect != "Allow" {
		t.Errorf("new statement not appended: %+v", policy.Statement[2])
	}
}
