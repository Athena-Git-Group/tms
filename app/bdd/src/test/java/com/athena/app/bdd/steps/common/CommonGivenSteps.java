package com.athena.app.bdd.steps.common;

import com.athena.app.bdd.AppiumWorld;
import com.athena.bddsupport.BackendChannel;
import io.cucumber.datatable.DataTable;
import io.cucumber.java.zh_tw.假設;

import java.util.Map;

public class CommonGivenSteps {

    private final AppiumWorld world;

    public CommonGivenSteps(AppiumWorld world) {
        this.world = world;
    }

    @假設("飯店有以下員工：")
    public void hotelHasStaff(DataTable table) {
        for (Map<String, String> row : table.asMaps()) {
            world.seedStaff(
                    requireCell(row, "姓名"),
                    requireCell(row, "部門"),
                    blankToNull(row.get("角色")),
                    optionalInt(row, "負責樓層"),
                    blankToNull(row.get("班次結束")),
                    blankToNull(row.get("狀態")));
        }
    }

    private static String blankToNull(String value) {
        return (value == null || value.isBlank()) ? null : value.trim();
    }

    private static Integer optionalInt(Map<String, String> row, String column) {
        String value = row.get(column);
        return (value == null || value.isBlank()) ? null : Integer.valueOf(value.trim());
    }

    private static String requireCell(Map<String, String> row, String column) {
        String value = row.get(column);
        if (value == null || value.isBlank()) {
            throw new IllegalArgumentException("Data Table 缺少必填欄位「" + column + "」：" + row);
        }
        return value;
    }

    /** 與 App 的 PoolDeptPreference.key 同名；app/mobile/test/pool_dept_preference_key_test.dart 釘住這個值。 */
    public static final String POOL_DEPT_PREFERENCE_KEY = "pool.dept";

    @假設("{string} 上次在待認領停在 {string}")
    public void lastPoolDeptWas(String managerName, String deptChinese) {
        world.writeLocalPreference(POOL_DEPT_PREFERENCE_KEY, BackendChannel.dept(deptChinese));
        world.restartApp();
        world.ensureLoggedInAs(world.staff(managerName));
    }
}
