import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import se.krka.kahlua.j2se.J2SEPlatform;
import se.krka.kahlua.luaj.compiler.LuaCompiler;
import se.krka.kahlua.stdlib.BaseLib;
import se.krka.kahlua.stdlib.CoroutineLib;
import se.krka.kahlua.j2se.MathLib;
import se.krka.kahlua.stdlib.StringLib;
import se.krka.kahlua.stdlib.TableLib;
import se.krka.kahlua.vm.JavaFunction;
import se.krka.kahlua.vm.KahluaTable;
import se.krka.kahlua.vm.KahluaThread;
import se.krka.kahlua.vm.KahluaUtil;

// 用遊戲本體的 Kahlua 跑離線測試：Kahlua 的字串是 UTF-16 code unit、gsub 回呼規則也和標準 Lua 不同，
// 標準 Lua 測不出這些差異（scripts/test_srj_ledger_json.lua 用它）。
// 用法：java -cp <遊戲>/projectzomboid.jar scripts/KahluaRun.java <遊戲目錄> <測試.lua> [參數…]
// 測試檔拿得到：KAHLUA_RUN = true、arg（參數表）、loadstring、stdout(s)（遊戲的 print 不寫到終端機）、readFile(path)（UTF-8，讀不到回 nil）、
// writeFileUtf8(path, s)、listDir(dir)（換行分隔的檔名）。測試檔回傳失敗數，0 才以 0 結束。
public class KahluaRun {
    public static void main(String[] args) throws Exception {
        var platform = J2SEPlatform.getInstance();
        KahluaTable env = platform.newTable();
        env.rawset("_G", env);
        BaseLib.register(env);
        MathLib.register(platform, env);
        StringLib.register(platform, env);
        CoroutineLib.register(platform, env);
        TableLib.register(platform, env);
        LuaCompiler.register(env);
        var thread = new KahluaThread(platform, env);
        thread.debugOwnerThread = Thread.currentThread();
        KahluaUtil.setupLibraryText(env, thread, Path.of(args[0], "stdlib.lua").toFile());

        env.rawset("KAHLUA_RUN", Boolean.TRUE);
        KahluaTable arg = platform.newTable();
        for (int i = 2; i < args.length; i++) arg.rawset((double) (i - 1), args[i]);
        env.rawset("arg", arg);
        env.rawset("stdout", (JavaFunction) (frame, n) -> {
            System.out.println(String.valueOf(frame.get(0)));
            return 0;
        });
        env.rawset("readFile", (JavaFunction) (frame, n) -> {
            try {
                return frame.push(Files.readString(Path.of((String) frame.get(0)), StandardCharsets.UTF_8));
            } catch (java.io.IOException e) {
                return frame.pushNil();
            }
        });
        env.rawset("writeFileUtf8", (JavaFunction) (frame, n) -> {
            try {
                Files.writeString(Path.of((String) frame.get(0)), (String) frame.get(1), StandardCharsets.UTF_8);
                return frame.push(Boolean.TRUE);
            } catch (java.io.IOException e) {
                return frame.pushNil();
            }
        });
        env.rawset("listDir", (JavaFunction) (frame, n) -> {
            try (var names = Files.list(Path.of((String) frame.get(0)))) {
                return frame.push(String.join("\n", names.map(p -> p.getFileName().toString()).toList()));
            } catch (java.io.IOException e) {
                return frame.pushNil();
            }
        });

        var source = Files.readString(Path.of(args[1]), StandardCharsets.UTF_8);
        Object[] result = thread.pcall(LuaCompiler.loadstring(source, "@" + args[1], env), new Object[0]);
        if (!Boolean.TRUE.equals(result[0])) {
            System.out.println("ERROR: " + java.util.Arrays.toString(result));
            System.exit(2);
        }
        System.exit(result.length > 1 && result[1] instanceof Double d && d == 0 ? 0 : 1);
    }
}
