package com.athena.app.bdd.steps.push;

import com.athena.app.bdd.AppiumWorld;
import com.athena.bddsupport.BackendChannel;
import io.cucumber.java.zh_tw.假設;

import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class PushGivenSteps {

    private static final Pattern TASK_SCREEN = Pattern.compile("^(\\d+) 的任務頁$");
    private static final Pattern POOL_HIGHLIGHT = Pattern.compile("^待認領並標亮 (\\d+)$");
    private static final Pattern HOME = Pattern.compile("^首頁$");
    private static final Pattern POOL_PLAIN = Pattern.compile("^待認領$");
    private static final Pattern TICKET_DETAIL = Pattern.compile("^(\\S+) 的工務單詳情$");
    private static final Pattern DEPT_POOL_HIGHLIGHT = Pattern.compile("^(房務|工務)待認領並標亮 (\\S+)$");

    private final AppiumWorld world;

    public PushGivenSteps(AppiumWorld world) {
        this.world = world;
    }

    @假設("{string} 收到一則推播 {string}，去處為 {string}")
    public void receivesPushWithDestination(String staffName, String title, String destination) {
        world.ensureLoggedInAs(world.staff(staffName));
        Matcher taskMatcher = TASK_SCREEN.matcher(destination);
        Matcher highlightMatcher = POOL_HIGHLIGHT.matcher(destination);
        Matcher ticketMatcher = TICKET_DETAIL.matcher(destination);
        Matcher deptPoolMatcher = DEPT_POOL_HIGHLIGHT.matcher(destination);

        if (deptPoolMatcher.matches()) {
            String dept = BackendChannel.dept(deptPoolMatcher.group(1));
            String key = deptPoolMatcher.group(2);
            String highlightTaskId;
            if ("engineering".equals(dept)) {
                highlightTaskId = ensurePoolRepairTicket(key, title);
            } else {
                world.ensurePoolTask(key, title);
                highlightTaskId = poolTaskIdByRoom(key);
            }
            world.sendPush(title, "", "pool", null, null, key, dept, highlightTaskId);
        } else if (taskMatcher.matches()) {
            String room = taskMatcher.group(1);
            world.sendPush(title, "", "task", room, taskIdByRoom(room), null);
        } else if (highlightMatcher.matches()) {
            String room = highlightMatcher.group(1);
            world.ensurePoolTask(room, title);
            world.sendPush(title, "", "pool", null, null, room);
        } else if (ticketMatcher.matches()) {
            String ticketNo = ticketMatcher.group(1);
            String taskId = world.backend().repairTicketRow(ticketNo).get("task_id").toString();
            world.sendPush(title, "", "ticket", null, taskId, null);
        } else if (HOME.matcher(destination).matches()) {
            world.sendPush(title, "", "home", null, null, null);
        } else if (POOL_PLAIN.matcher(destination).matches()) {
            world.sendPush(title, "", "pool", null, null, null);
        } else {
            throw new IllegalArgumentException("認不得的去處字串：「" + destination + "」");
        }
    }

    private String ensurePoolRepairTicket(String ticketNo, String title) {
        List<Map<String, Object>> existing = world.backend().queryRows(
                "SELECT task_id FROM repair_tickets WHERE tenant_id = ? AND ticket_no = ?",
                world.backend().ensureTenant(), ticketNo);
        if (!existing.isEmpty()) {
            return existing.get(0).get("task_id").toString();
        }
        Matcher room = Pattern.compile("^(\\d+)\\s").matcher(title);
        String roomNo = room.find() ? room.group(1) : BackendChannel.PUBLIC_AREA_ROOM_NO;
        boolean urgent = title.contains("急件");
        return world.backend().createRepairTicket(
                ticketNo, roomNo, "other", "pool", world.staff("阿美"), null, null, urgent).toString();
    }

    private String poolTaskIdByRoom(String roomNo) {
        List<Map<String, Object>> tasks = world.backend().queryRows("""
                SELECT t.id FROM tasks t
                JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id
                WHERE t.tenant_id = ? AND r.room_no = ? AND t.state = 'pool'
                """, world.backend().ensureTenant(), roomNo);
        if (tasks.size() != 1) {
            throw new IllegalStateException("房號「" + roomNo + "」在待認領池裡應剛好一張任務，實際 " + tasks.size());
        }
        return tasks.get(0).get("id").toString();
    }

    private String taskIdByRoom(String roomNo) {
        List<Map<String, Object>> tasks = world.backend().queryRows("""
                SELECT t.id FROM tasks t
                JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id
                WHERE t.tenant_id = ? AND r.room_no = ?
                """, world.backend().ensureTenant(), roomNo);
        return tasks.size() == 1 ? tasks.get(0).get("id").toString() : null;
    }
}
