@copy_refused_browser
Feature: A copy that can no longer be made
  As someone who stopped organizing a group
  I want a copy I had open to clear itself completely
  So that nothing of the huddl stays in the form I am typing in

  Scenario: The field I am typing in is emptied with the rest of the form
    Given I opened a copy of an online huddl as one of its group's organizers
    When I lose my organizer role
    And I type one more character into the title
    Then I am told that huddl can no longer be copied
    And every field of the form is empty of that huddl, the title included
    And the title still has keyboard focus

  Scenario: Changing the huddl's format keeps the keyboard in the format choice
    Given I opened a copy of an online huddl as one of its group's organizers
    When I lose my organizer role
    And I choose the hybrid format from the keyboard
    Then I am told that huddl can no longer be copied
    And every field of the form is empty of that huddl, the title included
    And the format choice still has keyboard focus
