.PHONY: app build test run clean

app build:
	./scripts/build-app.sh

test:
	./scripts/test.sh

run: app
	./scripts/run-app.sh

clean:
	rm -rf .build build

