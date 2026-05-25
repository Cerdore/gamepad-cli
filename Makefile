.PHONY: all run clean

TARGET  = gamepad-cli
SRC     = gamepad-cli.m
FRAMEWORKS = -framework GameController -framework CoreGraphics -framework Foundation -framework ApplicationServices
CFLAGS  = -fobjc-arc -Os

all: $(TARGET)

$(TARGET): $(SRC)
	clang -o $@ $< $(FRAMEWORKS) $(CFLAGS)
	@codesign --sign - --force $(TARGET) 2>/dev/null || true
	@echo "  Build: OK → ./$(TARGET)"

run: $(TARGET)
	./$(TARGET) $(ARGS)

clean:
	rm -f $(TARGET)
	@echo "  Clean: done"
