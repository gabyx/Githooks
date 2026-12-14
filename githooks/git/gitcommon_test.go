package git

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

func TestGetMainWorktree(t *testing.T) {
	root, err := filepath.EvalSymlinks(t.TempDir())
	require.NoError(t, err)

	// Git hooks can leave repository-local variables pointing to the caller's
	// repository. Clear Git's own list of those variables before making fixtures.
	localEnvCmd := exec.CommandContext(t.Context(), "git", "rev-parse", "--local-env-vars")
	localEnvCmd.Dir = root
	localEnv, err := localEnvCmd.Output()
	require.NoError(t, err)
	for _, key := range strings.Fields(string(localEnv)) {
		if value, exists := os.LookupEnv(key); exists {
			t.Cleanup(func() { assert.NoError(t, os.Setenv(key, value)) })
			require.NoError(t, os.Unsetenv(key))
		}
	}

	t.Setenv("GIT_CONFIG_NOSYSTEM", "1")
	t.Setenv("GIT_CONFIG_GLOBAL", os.DevNull)
	t.Setenv("GIT_ALLOW_PROTOCOL", "file")
	noHooks := t.TempDir()
	git := func(dir string, args ...string) {
		t.Helper()
		config := []string{
			"-c",
			"core.hooksPath=" + noHooks,
			"-c",
			"user.name=Test",
			"-c",
			"user.email=test@example.invalid",
			"-c",
			"commit.gpgsign=false",
		}
		cmd := exec.CommandContext(t.Context(), "git", append(config, args...)...)
		cmd.Dir = dir
		out, err := cmd.CombinedOutput()
		require.NoErrorf(t, err, "git %q: %s", args, out)
	}

	source := filepath.Join(root, "source")
	main := filepath.Join(root, "main")
	bare := filepath.Join(root, "bare.git")
	linked := filepath.Join(root, "linked")
	module := filepath.Join(main, "external", "lib")
	moduleGitDir := filepath.Join(main, ".git", "modules", "external", "lib")
	moduleLinked := filepath.Join(root, "module-linked")
	git(root, "init", "--template=", source)
	git(source, "commit", "--allow-empty", "-m", "Add submodule fixture")
	git(root, "init", "--template=", main)
	git(main, "-c", "protocol.file.allow=always", "submodule", "add", "--", source, "external/lib")
	git(main, "commit", "-m", "Add the submodule")
	git(main, "worktree", "add", "-b", "linked", linked)
	git(module, "worktree", "add", "-b", "linked", moduleLinked)
	git(root, "init", "--bare", "--template=", bare)

	for _, tt := range []struct{ name, dir, want string }{
		{"ordinary worktree", main, main},
		{"ordinary metadata", filepath.Join(main, ".git"), main},
		{"linked worktree", linked, main},
		{"bare repository", bare, bare},
		{"submodule worktree", module, module},
		{"submodule metadata", moduleGitDir, module},
		{"submodule linked worktree", moduleLinked, module},
	} {
		t.Run(tt.name, func(t *testing.T) {
			got, err := NewCtxAt(tt.dir).GetMainWorktree()
			require.NoError(t, err)
			assert.Equal(t, filepath.ToSlash(tt.want), got)
		})
	}
}
